require "rails_helper"

RSpec.describe "Users", type: :request do
  let!(:viewer) { User.create!(name: "Viewer", email: "viewer@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:profile_user) { User.create!(name: "Profile User", email: "profile@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:other_user) { User.create!(name: "Other", email: "other@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "프로필 책", authors_text: "저자") }
  let!(:shelf_book) { Book.create!(title: "프로필 서재 전용 책", authors_text: "저자") }
  let!(:profile_shelf_sticker) { StickerDefinition.create!(key: "users_spec_profile_shelf_unique_sticker", name: "PROFILE_SHELF_UNIQUE_STICKER") }
  let!(:profile_entry) do
    entry = profile_user.bookshelf_entries.create!(book: shelf_book)
    entry.user_book.update!(status: :reading)
    entry
  end
  let!(:profile_jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: profile_user, content: "Profile Jjaek") }
  let!(:profile_friend_jjaek) { profile_user.jjaeks.create!(content: "Book friend profile Jjaek", visibility: :book_friends) }
  let!(:profile_private_jjaek) { profile_user.jjaeks.create!(content: "Private profile Jjaek", visibility: :private_jjaek) }
  let!(:other_jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: other_user, content: "Other private", visibility: :private_jjaek) }
  let!(:activity_book) { Book.create!(title: "프로필 활동 책", authors_text: "저자") }

  before do
    profile_entry.user_book.sticker_definitions << profile_shelf_sticker
  end

  describe "GET /users/:id" do
    it "redirects guests to sign in" do
      get user_path(profile_user)

      expect(response).to redirect_to(new_user_session_path)
    end

    it "offers the same back link to the owner's profile from all three account pages" do
      sign_in viewer
      profile_path = user_path(viewer)
      get profile_path
      profile_header = Nokogiri::HTML(response.body).at_css("#profile-header")

      [ account_content_history_path, account_relationships_path, account_settings_path ].each do |path|
        destination = profile_header.at_css("a[href='#{path}']")
        expect(destination).to be_present

        get destination["href"]
        expect(response).to have_http_status(:ok)
        back_link = Nokogiri::HTML(response.body).at_css("main a[data-back-link]")
        expect(back_link["href"]).to eq(profile_path)
        expect(back_link.text.squish).to eq(I18n.t("jjaeks.actions.back"))
      end
    end

    it "shows the fixed administrator identity and only the account settings action on the administrator profile" do
      profile_user.update_column(:global_admin, true)
      legacy_post = profile_user.jjaeks.create!(content: "Previous administrator profile activity")
      sign_in viewer
      get user_path(profile_user)
      expect(response).to redirect_to(root_path)

      sign_in profile_user
      get user_path(profile_user)
      page = Nokogiri::HTML(response.body)
      header = page.at_css("#profile-header")
      expect(header.at_css("h1").text).to eq("시스템 관리자")
      expect(header.at_css("img")["src"]).to include("logo_black_mini")
      expect(header.at_css("img")["alt"]).to eq("시스템 관리자")
      expect(header.at_css("p")).to be_nil
      expect(page.css("main a").map { |link| link["href"] }).to eq([ account_settings_path ])
      expect(page.at_css("main form")).to be_nil
      expect(page.at_css("main").text).not_to include(legacy_post.content, profile_user.name)

      get user_path(other_user)
      expect(Nokogiri::HTML(response.body).at_css("#profile-header h1").text).to eq(other_user.name)
    end

    it "shows public books summary and only public jjaeks to unrelated users" do
      sign_in viewer

      get user_path(profile_user)

      page = Nokogiri::HTML(response.body)
      profile_header = page.at_css("#profile-header")
      expect(profile_header.at_css(%(a[href="#{account_relationships_path}"]))).to be_nil
      expect(profile_header.at_css(%(a[href="#{account_settings_path}"]))).to be_nil
      expect(response.body).to include("user_profile_")
      expect(response.body).to include("_512")
      profile_link = page.at_css(%(body > header[data-controller="mobile-navigation"] nav a[href="#{user_path(viewer)}"]))
      expect(profile_link).to be_present
      expect(profile_link["aria-label"]).to eq(viewer.name)
      expect(profile_link.at_css('img[alt=""][src*="user_profile_"][src*="_128"]')).to be_present
      expect(response.body).to include(I18n.t("users.profile.public_books_title"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_title"))
      expect(response.body).to include("프로필 서재 전용 책")
      expect(response.body).to include("저자")
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.statuses.reading"))
      expect(response.body).not_to include("PROFILE_SHELF_UNIQUE_STICKER")
      expect(response.body).not_to include(I18n.t("users.profile.view_library"))
      expect(response.body).to include("Profile Jjaek")
      card = page.at_css("#jjaek_#{profile_jjaek.id}")
      panel_id = "comments_panel_profile_#{profile_user.id}_jjaek_#{profile_jjaek.id}"
      link = card.at_css("#comment_action_jjaek_#{profile_jjaek.id} a")
      expect(link.text.strip).to eq(I18n.t("jjaeks.meta.comments", count: 0))
      expect(link["href"]).to eq(jjaek_comments_path(profile_jjaek, comments_context: :profile, profile_user_id: profile_user.id))
      expect(link["data-turbo-stream"]).to eq("true")
      expect(link["aria-expanded"]).to eq("false")
      expect(link["aria-controls"]).to eq(panel_id)
      expect(card.at_css("##{panel_id}")).to be_present
      expect(response.body).not_to include("Book friend profile Jjaek")
      expect(response.body).not_to include("Private profile Jjaek")
      expect(response.body).not_to include("Other private")
      expect(response.body).to include(I18n.t("users.profile.activity_title"))
    end

    it "preserves profile Jjaek investigation while limiting a global admin to public books without friendship" do
      global_admin = User.create!(name: "Global admin", email: "profile-global-admin@example.com", password: "password123!", global_admin: true)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "ADMIN_BOOK_FRIENDS_SHELF",
        visibility: :book_friends,
        book_title: "ADMIN_BOOK_FRIENDS_BOOK",
        status: :reading
      )
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "ADMIN_PRIVATE_SHELF",
        visibility: :private,
        book_title: "ADMIN_PRIVATE_BOOK",
        status: :finished
      )
      sign_in global_admin

      get user_path(profile_user)

      expect(response.body).to include("Profile Jjaek", "Book friend profile Jjaek", "Private profile Jjaek")
      expect(response.body).not_to include("Other private")
      expect(page_text).not_to include("Profile User님이 책을 서재에 담았습니다.")
      expect(response.body).to include("프로필 서재 전용 책")
      expect(response.body).not_to include("ADMIN_BOOK_FRIENDS_BOOK", "ADMIN_PRIVATE_BOOK")
      expect(response.body).to include(I18n.t("bookshelf_entries.statuses.reading"))
      expect(response.body).not_to include(I18n.t("users.profile.view_library"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
    end

    it "hides private books and activities from an ordinary book friend when shelf visibility changes" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      entries = [ :public, :book_friends ].map do |visibility|
        _, entry = create_profile_bookshelf_entry(
          user: profile_user, bookshelf_name: "PROFILE_#{visibility}_SHELF", visibility: visibility,
          book_title: "PROFILE_#{visibility}_BOOK"
        )
        entry
      end
      private_shelf, private_entry = create_profile_bookshelf_entry(
        user: profile_user, bookshelf_name: "PROFILE_PRIVATE_SHELF", visibility: :public,
        book_title: "PROFILE_PRIVATE_BOOK"
      )
      entries << private_entry
      activities = entries.map do |entry|
        BookActivity.create!(user: profile_user, book: entry.book, bookshelf_entry: entry, action: :added_to_shelf)
      end
      sign_in viewer

      get user_path(profile_user)
      expect(response.body).to include(private_entry.book.title, %(id="book_activity_#{activities.last.id}"))

      private_shelf.update!(visibility: :private)
      get user_path(profile_user)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(*entries.first(2).map { |entry| entry.book.title })
      activities.first(2).each { |activity| expect(response.body).to include(%(id="book_activity_#{activity.id}")) }
      expect(response.body).not_to include(private_entry.book.title, %(id="book_activity_#{activities.last.id}"))

      entries.first.move_to_bookshelf!(private_shelf)
      get user_path(profile_user)

      expect(response.body).not_to include(entries.first.book.title, %(id="book_activity_#{activities.first.id}"))
      expect(response.body).to include(entries.second.book.title, %(id="book_activity_#{activities.second.id}"))
    end

    it "omits a global admin's legacy books and activities from their profile" do
      viewer.update_column(:global_admin, true)
      _, entry = create_profile_bookshelf_entry(
        user: viewer, bookshelf_name: "ADMIN_OWN_PRIVATE_SHELF", visibility: :private,
        book_title: "ADMIN_OWN_PRIVATE_BOOK"
      )
      activity = BookActivity.create!(user: viewer, book: entry.book, bookshelf_entry: entry, action: :added_to_shelf)
      sign_in viewer

      get user_path(viewer)

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(entry.book.title, %(id="book_activity_#{activity.id}"))
      expect(Nokogiri::HTML(response.body).at_css("main a[href='#{account_settings_path}']")).to be_present
    end

    it "applies group access to group jjaeks on an author's profile" do
      public_group = Group.create!(lifecycle_status: :active, group_admin: profile_user, name: "Profile public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin: profile_user, name: "Profile approval", group_type: :approval_group)
      private_group = Group.create!(lifecycle_status: :active, group_admin: profile_user, name: "Profile private", group_type: :private_group)
      public_jjaek = profile_user.jjaeks.create!(group: public_group, content: "PROFILE_PUBLIC_GROUP_REQUEST")
      approval_jjaek = profile_user.jjaeks.create!(group: approval_group, content: "PROFILE_APPROVAL_GROUP_REQUEST")
      private_jjaek = profile_user.jjaeks.create!(group: private_group, content: "PROFILE_PRIVATE_GROUP_REQUEST")
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      viewer.active_follows.create!(followee: profile_user)
      sign_in viewer

      get user_path(profile_user)
      expect(response.body).to include(public_jjaek.content)
      expect(response.body).not_to include(approval_jjaek.content)
      expect(response.body).not_to include(private_jjaek.content)

      approval_group.group_memberships.create!(user: viewer, status: :active)
      private_group.group_memberships.create!(user: viewer, status: :active)
      get user_path(profile_user)
      expect(response.body).to include(public_jjaek.content, approval_jjaek.content, private_jjaek.content)

      sign_out viewer
      global_admin = User.create!(name: "Global admin", email: "profile-group-global-admin@example.com", password: "password123!", global_admin: true)
      sign_in global_admin
      get user_path(profile_user)
      expect(response.body).to include(public_jjaek.content, approval_jjaek.content, private_jjaek.content)
    end

    it "shows public books summary and only public jjaeks to follow-only users" do
      viewer.active_follows.create!(followee: profile_user)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.public_books_title"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_title"))
      expect(response.body).to include("프로필 서재 전용 책")
      expect(response.body).to include("Profile Jjaek")
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.statuses.reading"))
      expect(response.body).not_to include("PROFILE_SHELF_UNIQUE_STICKER")
      expect(response.body).not_to include(I18n.t("users.profile.view_library"))
      expect(response.body).not_to include("Book friend profile Jjaek")
      expect(response.body).not_to include("Private profile Jjaek")
      expect(response.body).to include(I18n.t("users.profile.activity_title"))
    end

    it "shows summarized shelf entries, book-friend jjaeks, and a profile-context form to accepted book friends" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.public_books_title"))
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
      expect(response.body).not_to include(I18n.t("bookshelves.form.title"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
      expect(response.body).to include("프로필 서재 전용 책")
      expect(response.body).to include(I18n.t("bookshelf_entries.statuses.reading"))
      expect(response.body).to include("PROFILE_SHELF_UNIQUE_STICKER")
      expect(response.body).to include("Profile Jjaek")
      expect(response.body).to include("Book friend profile Jjaek")
      expect(response.body).not_to include("Private profile Jjaek")
      expect(response.body).to include(I18n.t("users.profile.view_library"))
      expect(response.body).to include(user_library_path(profile_user))
      expect(response.body).to include('name="jjaek[target_user_id]"')
      form = Nokogiri::HTML(response.body).at_css("form[action='#{jjaeks_path}']")
      expect(form.ancestors("dialog")).to be_empty
      expect(form.text).to include(I18n.t("jjaeks.form.profile_conversation", name: profile_user.name))
      expect(form.css("[name='jjaek[visibility]']")).to be_empty
    end

    it "shows the user's own summarized shelf, library link, and private jjaeks without a profile-context form" do
      own_book = Book.create!(title: "내 책", authors_text: "저자")
      own_sticker = StickerDefinition.create!(key: "users_spec_own_profile_shelf_sticker", name: "OWN_PROFILE_SHELF_STICKER")
      own_entry = viewer.bookshelf_entries.create!(book: own_book)
      own_entry.user_book.update!(status: :finished)
      own_entry.user_book.sticker_definitions << own_sticker
      viewer.jjaeks.create!(content: "내 비공개 짹", visibility: :private_jjaek)
      sign_in viewer

      get user_path(viewer)

      profile_header = Nokogiri::HTML(response.body).at_css("#profile-header")
      expect(profile_header.at_css("img.h-24.w-24.rounded-full")["alt"]).to eq(viewer.name)
      expect(profile_header.at_css(%(a[href="#{account_relationships_path}"]))).to be_present
      expect(profile_header.at_css(%(a[href="#{account_settings_path}"]))).to be_present
      expect(response.body).to include("내 책")
      expect(response.body).to include(I18n.t("bookshelf_entries.statuses.finished"))
      expect(response.body).to include("OWN_PROFILE_SHELF_STICKER")
      expect(response.body).to include("내 비공개 짹")
      expect(response.body).to include(I18n.t("users.profile.public_books_title"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_title"))
      expect(response.body).to include(I18n.t("users.profile.view_library"))
      expect(response.body).to include(user_library_path(viewer))
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
      expect(response.body).not_to include(I18n.t("bookshelves.form.title"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
      expect(response.body).not_to include('name="jjaek[target_user_id]"')
    end

    it "shows up to four profile books without carousel controls" do
      books = 4.times.map do |index|
        Book.create!(title: "PROFILE_SUMMARY_BOOK_#{index}", authors_text: "Author")
      end
      books.each { |book| viewer.bookshelf_entries.create!(book:) }
      sign_in viewer

      get user_path(viewer)

      page = Nokogiri::HTML(response.body)
      summary = page.at_css("[data-profile-books-summary]")
      expect(summary.css("[data-profile-books-carousel-target='page']").size).to eq(1)
      expect(summary.css("[data-bookshelf-entry-id]").size).to eq(4)
      expect(summary.at_css("[data-profile-books-carousel-target='previous']")).to be_nil
      expect(summary.at_css("[data-profile-books-carousel-target='next']")).to be_nil
      expect(summary.text).not_to include(I18n.t("users.profile.no_reading_status"))
      expect(summary.css("[data-reading-status], [data-reading-sticker]")).to be_empty
      expect(summary.css("[data-reading-status-row]").size).to eq(4)
      expect(summary.css("[data-reading-stickers-row]").size).to eq(4)
      books.each do |book|
        expect(summary.at_css(%(a[href="#{book_path(book, return_to: user_path(viewer))}"]))).to be_present
      end
      expect(page.at_css(%(a[href="#{user_library_path(viewer)}"]))).to be_present
    end

    it "groups more than four profile books into carousel pages" do
      5.times do |index|
        viewer.bookshelf_entries.create!(book: Book.create!(title: "CAROUSEL_BOOK_#{index}", authors_text: "Author"))
      end
      sign_in viewer

      get user_path(viewer)

      summary = Nokogiri::HTML(response.body).at_css("[data-profile-books-summary]")
      pages = summary.css("[data-profile-books-carousel-target='page']")
      expect(pages.map { |page| page.css("[data-bookshelf-entry-id]").size }).to eq([ 4, 1 ])
      expect(summary.at_css("[data-profile-books-carousel-target='previous']")).to be_present
      expect(summary.at_css("[data-profile-books-carousel-target='next']")).to be_present
      expect(summary.at_css("[data-profile-books-carousel-target='position']").text).to include("1 / 2")
    end

    it "prepares up to six responsive profile sticker icons with an accessible initial summary" do
      book = Book.create!(title: "STICKER_OVERFLOW_BOOK", authors_text: "Author")
      entry = viewer.bookshelf_entries.create!(book:)
      entry.user_book.update!(status: :reading)
      stickers = 7.times.map do |index|
        StickerDefinition.create!(key: "profile_overflow_#{index}", name: "OVERFLOW_STICKER_#{index}")
      end
      entry.user_book.sticker_definitions << stickers
      sign_in viewer

      get user_path(viewer)

      card = Nokogiri::HTML(response.body).at_css("[data-profile-books-summary] [data-bookshelf-entry-id='#{entry.id}']")
      expect(card.text).to include(I18n.t("bookshelf_entries.statuses.reading"))
      icons = card.css("[data-reading-sticker]")
      expect(icons.map { |icon| icon["aria-label"] }).to eq(stickers.first(6).map(&:name))
      expect(icons.map { |icon| icon["data-reading-sticker"] }).to eq(stickers.first(6).map(&:key))
      expect(icons.all? { |icon| icon.at_css("svg") && icon.text.empty? && icon["title"] == icon["aria-label"] }).to be(true)
      overflow = card.at_css("[data-reading-sticker-overflow]")
      expect(overflow.text).to eq("+4")
      expect(overflow["title"]).to eq(stickers.drop(3).map(&:name).join(", "))
      expect(overflow["aria-label"]).to include(stickers.drop(3).map(&:name).join(", "))
      expect(overflow["tabindex"]).to eq("0")
      row = card.at_css("[data-reading-stickers-row]")
      expect(row["data-controller"]).to eq("sticker-overflow")
      expect(JSON.parse(row["data-sticker-overflow-extra-names-value"])).to eq(stickers.drop(6).map(&:name))
      expect(card.at_css(%(a[href="#{book_path(book, return_to: user_path(viewer))}"]))).to be_present
    end

    it "shows an empty public books message to unrelated users without library controls" do
      profile_user.bookshelf_entries.destroy_all
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.empty_public_books"))
      expect(response.body).not_to include(I18n.t("users.profile.view_library"))
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
    end

    it "shows the owner private books summary without bookshelf tabs" do
      create_profile_bookshelf_entry(
        user: viewer,
        bookshelf_name: "OWNER_PRIVATE_TAB_SHELF",
        visibility: :private,
        book_title: "OWNER_PRIVATE_TAB_BOOK"
      )
      sign_in viewer

      get user_path(viewer)

      expect(response.body).to include("OWNER_PRIVATE_TAB_BOOK")
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include("OWNER_PRIVATE_TAB_SHELF")
    end

    it "does not show the bookshelf create form on the user's own profile" do
      sign_in viewer

      get user_path(viewer)

      expect(response.body).not_to include(I18n.t("bookshelves.form.title"))
      expect(response.body).not_to include('name="bookshelf[name]"')
      expect(response.body).not_to include('name="bookshelf[visibility]"')
      expect(response.body).not_to include('name="bookshelf[color_key]"')
    end

    it "does not show bookshelf edit and delete controls for an owned empty non-default bookshelf on the profile" do
      bookshelf = viewer.bookshelves.create!(name: "관리할 빈 책장", visibility: :private, color_key: "green")
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id)

      expect(response.body).not_to include('data-action="bookshelf-management-modal#openEdit"')
      expect(response.body).not_to include(I18n.t("bookshelves.actions.update"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.destroy"))
      expect(response.body).not_to include('name="bookshelf[color_key]"')
      expect(response.body).not_to include("bg-green-600")
    end

    it "does not show bookshelf ordering controls for an owned regular bookshelf on the profile" do
      viewer.bookshelves.create!(name: "순서 앞 책장")
      bookshelf = viewer.bookshelves.create!(name: "순서 가운데 책장")
      viewer.bookshelves.create!(name: "순서 뒤 책장")
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id)

      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_up"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_down"))
    end

    it "does not show bookshelf edit or delete controls for the default bookshelf" do
      sign_in viewer

      get user_path(viewer, bookshelf_id: viewer.default_bookshelf.id)

      expect(response.body).not_to include('data-action="bookshelf-management-modal#openEdit"')
      expect(response.body).not_to include(I18n.t("bookshelves.actions.update"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.destroy"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_up"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_down"))
    end

    it "does not show bookshelf edit or delete controls on another user's profile" do
      bookshelf = profile_user.bookshelves.create!(name: "타인 관리 숨김 책장", visibility: :public)
      sign_in viewer

      get user_path(profile_user, bookshelf_id: bookshelf.id)

      expect(response.body).not_to include('data-action="bookshelf-management-modal#openEdit"')
      expect(response.body).not_to include(I18n.t("bookshelves.actions.update"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.destroy"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_up"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_down"))
    end

    it "does not show bookshelf tabs after moving bookshelf order" do
      first = viewer.bookshelves.create!(name: "ORDER_BEFORE")
      second = viewer.bookshelves.create!(name: "ORDER_AFTER")
      sign_in viewer

      patch reorder_bookshelves_path, params: { bookshelf_ids: [ second.id, first.id ], previous_bookshelf_ids: [ first.id, second.id ] }
      get user_path(viewer, bookshelf_id: first.id)

      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(user_path(viewer, bookshelf_id: first.id))
      expect(response.body).not_to include(user_path(viewer, bookshelf_id: second.id))
    end

    it "does not show bookshelf tab color or management controls on another user's profile" do
      bookshelf = profile_user.bookshelves.create!(name: "색상 보이는 책장", visibility: :public, color_key: "blue")
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user, bookshelf_id: bookshelf.id)

      expect(response.body).not_to include("bg-blue-600")
      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include('data-action="bookshelf-management-modal#openEdit"')
      expect(response.body).not_to include('name="bookshelf[color_key]"')
    end

    it "does not show the bookshelf create form on another user's profile" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user)
      expect(response.body).not_to include('name="bookshelf[name]"')

      sign_out viewer
      stranger_viewer = User.create!(name: "Create Form Stranger", email: "create-form-stranger@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in stranger_viewer

      get user_path(profile_user)
      expect(response.body).not_to include('name="bookshelf[name]"')

      stranger_viewer.active_follows.create!(followee: profile_user)
      get user_path(profile_user)
      expect(response.body).not_to include('name="bookshelf[name]"')
    end

    it "shows public and book-friends books summary without bookshelf tabs to accepted book friends" do
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FRIEND_VISIBLE_TAB_SHELF",
        visibility: :book_friends,
        book_title: "FRIEND_VISIBLE_TAB_BOOK"
      )
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FRIEND_HIDDEN_PRIVATE_TAB_SHELF",
        visibility: :private,
        book_title: "FRIEND_HIDDEN_PRIVATE_TAB_BOOK"
      )
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).to include("FRIEND_VISIBLE_TAB_BOOK")
      expect(response.body).not_to include("FRIEND_HIDDEN_PRIVATE_TAB_SHELF")
      expect(response.body).not_to include("FRIEND_HIDDEN_PRIVATE_TAB_BOOK")
    end

    it "does not show bookshelf tabs to strangers" do
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "STRANGER_HIDDEN_FRIEND_TAB_SHELF",
        visibility: :book_friends,
        book_title: "STRANGER_HIDDEN_FRIEND_TAB_BOOK"
      )
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "STRANGER_HIDDEN_PRIVATE_TAB_SHELF",
        visibility: :private,
        book_title: "STRANGER_HIDDEN_PRIVATE_TAB_BOOK"
      )
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include("STRANGER_HIDDEN_FRIEND_TAB_SHELF")
      expect(response.body).not_to include("STRANGER_HIDDEN_PRIVATE_TAB_SHELF")
    end

    it "does not show bookshelf tabs to follow-only users" do
      viewer.active_follows.create!(followee: profile_user)
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FOLLOW_ONLY_HIDDEN_FRIEND_TAB_SHELF",
        visibility: :book_friends,
        book_title: "FOLLOW_ONLY_HIDDEN_FRIEND_TAB_BOOK"
      )
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FOLLOW_ONLY_HIDDEN_PRIVATE_TAB_SHELF",
        visibility: :private,
        book_title: "FOLLOW_ONLY_HIDDEN_PRIVATE_TAB_BOOK"
      )
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include("FOLLOW_ONLY_HIDDEN_FRIEND_TAB_SHELF")
      expect(response.body).not_to include("FOLLOW_ONLY_HIDDEN_PRIVATE_TAB_SHELF")
    end

    it "does not use selected bookshelf tabs on an accepted book friend's profile" do
      selected_shelf, = create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "SELECTED_TAB_SHELF",
        visibility: :public,
        book_title: "SELECTED_TAB_BOOK"
      )
      create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "UNSELECTED_TAB_SHELF",
        visibility: :public,
        book_title: "UNSELECTED_TAB_BOOK"
      )
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user, bookshelf_id: selected_shelf.id)

      expect(response.body).not_to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).to include("SELECTED_TAB_BOOK")
      expect(response.body).to include("UNSELECTED_TAB_BOOK")
      expect(response.body).to include("프로필 서재 전용 책")
    end

    it "keeps recent sort by default" do
      bookshelf = viewer.bookshelves.create!(name: "RECENT_SORT_SHELF")
      older = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "RECENT_SORT_OLDER")
      newer = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "RECENT_SORT_NEWER")
      older.update!(updated_at: 2.days.ago)
      newer.update!(updated_at: 1.day.ago)
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id)

      expect_text_order("RECENT_SORT_NEWER", "RECENT_SORT_OLDER")
    end

    it "does not sort profile summary entries by title param" do
      bookshelf = viewer.bookshelves.create!(name: "TITLE_SORT_SHELF")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "TITLE_SORT_Z")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "TITLE_SORT_A")
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id, sort: "title")

      expect(response.body).to include("TITLE_SORT_Z")
      expect(response.body).to include("TITLE_SORT_A")
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
    end

    it "does not sort profile summary entries by author param" do
      bookshelf = viewer.bookshelves.create!(name: "AUTHOR_SORT_SHELF")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "AUTHOR_SORT_B_BOOK", authors_text: "ZZZ Author")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "AUTHOR_SORT_A_BOOK", authors_text: "AAA Author")
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id, sort: "author")

      expect(response.body).to include("AUTHOR_SORT_B_BOOK")
      expect(response.body).to include("AUTHOR_SORT_A_BOOK")
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
    end

    it "does not sort profile summary entries by status param" do
      bookshelf = viewer.bookshelves.create!(name: "STATUS_SORT_SHELF")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "STATUS_SORT_FINISHED", status: :finished)
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "STATUS_SORT_WISH", status: :wish)
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id, sort: "status")

      expect(response.body).to include("STATUS_SORT_FINISHED")
      expect(response.body).to include("STATUS_SORT_WISH")
      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
    end

    it "falls back to recent sort for unsupported sort values" do
      bookshelf = viewer.bookshelves.create!(name: "BAD_SORT_SHELF")
      older = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "BAD_SORT_OLDER")
      newer = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "BAD_SORT_NEWER")
      older.update!(updated_at: 2.days.ago)
      newer.update!(updated_at: 1.day.ago)
      sign_in viewer

      get user_path(viewer, bookshelf_id: bookshelf.id, sort: "unknown")

      expect_text_order("BAD_SORT_NEWER", "BAD_SORT_OLDER")
    end

    it "does not filter profile summary entries by selected bookshelf" do
      selected_shelf = viewer.bookshelves.create!(name: "SELECTED_SORT_SHELF")
      unselected_shelf = viewer.bookshelves.create!(name: "UNSELECTED_SORT_SHELF")
      create_bookshelf_entry(user: viewer, bookshelf: selected_shelf, book_title: "SELECTED_SORT_BOOK")
      create_bookshelf_entry(user: viewer, bookshelf: unselected_shelf, book_title: "UNSELECTED_SORT_BOOK")
      sign_in viewer

      get user_path(viewer, bookshelf_id: selected_shelf.id, sort: "title")

      expect(response.body).to include("SELECTED_SORT_BOOK")
      expect(response.body).to include("UNSELECTED_SORT_BOOK")
    end

    it "keeps status and stickers hidden from strangers when sorting" do
      bookshelf = profile_user.bookshelves.create!(name: "STRANGER_SORT_SHELF", visibility: :public)
      entry = create_bookshelf_entry(user: profile_user, bookshelf: bookshelf, book_title: "STRANGER_SORT_BOOK", status: :finished)
      entry.user_book.sticker_definitions << profile_shelf_sticker
      sign_in viewer

      get user_path(profile_user, bookshelf_id: bookshelf.id, sort: "status")

      expect(response.body).to include("STRANGER_SORT_BOOK")
      expect(response.body).not_to include(I18n.t("bookshelf_entries.statuses.finished"))
      expect(response.body).not_to include("PROFILE_SHELF_UNIQUE_STICKER")
    end

    it "does not show bookshelf tab sort links on the profile" do
      first_shelf = viewer.bookshelves.create!(name: "SORT_LINK_FIRST")
      second_shelf = viewer.bookshelves.create!(name: "SORT_LINK_SECOND")
      sign_in viewer

      get user_path(viewer, bookshelf_id: first_shelf.id, sort: "title")

      expect(response.body).not_to include(CGI.escapeHTML(user_path(viewer, bookshelf_id: second_shelf.id, sort: "title")))
    end

    it "does not show the bookshelf entry sort UI on the profile" do
      sign_in viewer

      get user_path(viewer)

      expect(response.body).not_to include(I18n.t("users.profile.bookshelf_sort.label"))
      expect(response.body).not_to include('name="sort"')
    end

    it "falls back to an accessible bookshelf when the requested bookshelf is not allowed" do
      hidden_shelf, = create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FALLBACK_HIDDEN_PRIVATE_TAB_SHELF",
        visibility: :private,
        book_title: "FALLBACK_HIDDEN_PRIVATE_TAB_BOOK"
      )
      sign_in viewer

      get user_path(profile_user, bookshelf_id: hidden_shelf.id)

      expect(response.body).to include("프로필 서재 전용 책")
      expect(response.body).not_to include("FALLBACK_HIDDEN_PRIVATE_TAB_BOOK")
    end

    it "shows status and stickers in a summarized bookshelf entry to the owner" do
      selected_shelf, = create_profile_bookshelf_entry(
        user: viewer,
        bookshelf_name: "OWNER_DETAILS_TAB_SHELF",
        visibility: :private,
        book_title: "OWNER_DETAILS_TAB_BOOK",
        status: :finished,
        sticker_name: "OWNER_DETAILS_UNIQUE_STICKER"
      )
      sign_in viewer

      get user_path(viewer, bookshelf_id: selected_shelf.id)

      expect(response.body).to include(I18n.t("bookshelf_entries.statuses.finished"))
      expect(response.body).to include("OWNER_DETAILS_UNIQUE_STICKER")
      summary = Nokogiri::HTML(response.body).at_css("[data-profile-books-summary]")
      expect(summary.at_css('[data-reading-status="finished"] svg')).to be_present
      expect(summary.at_css('[data-reading-sticker] svg')).to be_present
    end

    it "shows status and stickers in a summarized bookshelf entry to accepted book friends" do
      selected_shelf, = create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "FRIEND_DETAILS_TAB_SHELF",
        visibility: :book_friends,
        book_title: "FRIEND_DETAILS_TAB_BOOK",
        status: :finished,
        sticker_name: "FRIEND_DETAILS_UNIQUE_STICKER"
      )
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user, bookshelf_id: selected_shelf.id)

      expect(response.body).to include("FRIEND_DETAILS_TAB_BOOK")
      expect(response.body).to include(I18n.t("bookshelf_entries.statuses.finished"))
      expect(response.body).to include("FRIEND_DETAILS_UNIQUE_STICKER")
    end

    it "hides status and stickers in a public bookshelf from strangers" do
      selected_shelf, = create_profile_bookshelf_entry(
        user: profile_user,
        bookshelf_name: "STRANGER_DETAILS_TAB_SHELF",
        visibility: :public,
        book_title: "STRANGER_DETAILS_TAB_BOOK",
        status: :finished,
        sticker_name: "STRANGER_DETAILS_UNIQUE_STICKER"
      )
      sign_in viewer

      get user_path(profile_user, bookshelf_id: selected_shelf.id)

      expect(response.body).to include("STRANGER_DETAILS_TAB_BOOK")
      expect(response.body).not_to include(I18n.t("bookshelf_entries.statuses.finished"))
      expect(response.body).not_to include("STRANGER_DETAILS_UNIQUE_STICKER")
    end

    it "does not show the bookshelf move select on the owner's profile" do
      viewer.bookshelf_entries.create!(book: Book.create!(title: "MOVE_SELECT_VISIBLE_BOOK", authors_text: "저자"))
      sign_in viewer

      get user_path(viewer)

      expect(response.body).not_to include('name="bookshelf_id"')
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
    end

    it "does not show the bookshelf move select to accepted book friends, strangers, or follow-only users" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      get user_path(profile_user)
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))

      sign_out viewer
      stranger_viewer = User.create!(name: "Stranger Viewer", email: "stranger-viewer@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in stranger_viewer

      get user_path(profile_user)
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))

      stranger_viewer.active_follows.create!(followee: profile_user)
      get user_path(profile_user)
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
    end

    it "labels a self-targeted profile jjaek as the user's general jjaek" do
      viewer.jjaeks.create!(target_user: viewer, content: "SELF_TARGETED_PROFILE_JJAEK", visibility: :private_jjaek)
      sign_in viewer

      get user_path(viewer)

      expect(page_text).to include("Viewer님의 짹")
      expect(response.body).to include(user_path(viewer))
      expect(page_text).not_to include("Viewer님이 Viewer님에게 남긴 짹")
      expect(response.body).to include("SELF_TARGETED_PROFILE_JJAEK")
    end

    it "shows the user's own Jjaeks and BookActivity in one recent activity section" do
      viewer.jjaeks.create!(content: "내 최근 짹", visibility: :private_jjaek)
      BookActivity.create!(user: viewer, book: activity_book, bookshelf_entry: viewer.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      get user_path(viewer)

      expect(response.body).to include(I18n.t("users.profile.activity_title"))
      expect(response.body).not_to include("책 활동")
      expect(response.body).not_to include("최근 Jjaek")
      expect(response.body).to include("내 최근 짹")
      expect(response.body).to include("user_profile_")
      expect(response.body).to include(%(alt="#{viewer.name}"))
      expect(page_text).to include("Viewer님이 책을 서재에 담았습니다.")
    end

    it "shows an empty recent activity message on the user's own profile" do
      sign_in viewer

      get user_path(viewer)

      expect(response.body).to include(I18n.t("users.profile.activity_title"))
      expect(response.body).to include(I18n.t("users.profile.empty_activity"))
    end

    it "shows visible Jjaeks and BookActivity on an accepted book friend's profile" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.activity_title"))
      expect(response.body).to include("Profile Jjaek")
      expect(response.body).to include("Book friend profile Jjaek")
      expect(page_text).to include("Profile User님이 책을 서재에 담았습니다.")
    end

    it "shows a ReJjaek on the profile when the quoted original is visible to the viewer" do
      original = other_user.jjaeks.create!(content: "PROFILE_REQUOTE_VISIBLE_ORIGINAL", visibility: :public_jjaek)
      profile_user.jjaeks.create!(
        quoted_jjaek: original,
        content: "PROFILE_REQUOTE_VISIBLE_BODY",
        visibility: :public_jjaek
      )
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include("PROFILE_REQUOTE_VISIBLE_BODY")
      expect(response.body).to include("PROFILE_REQUOTE_VISIBLE_ORIGINAL")
      expect(response.body).to include(other_user.name)
      expect(response.body).to include(user_path(other_user))
      expect(page_text).to include("Profile User님이 Other님의 짹을 다시짹")
    end

    it "does not show BookActivity on a stranger's profile" do
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.activity_title"))
      expect(page_text).not_to include("Profile User님이 책을 서재에 담았습니다.")
    end

    it "does not show BookActivity on a follow-only user's profile" do
      viewer.active_follows.create!(followee: profile_user)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).to include(I18n.t("users.profile.activity_title"))
      expect(page_text).not_to include("Profile User님이 책을 서재에 담았습니다.")
    end

    it "shows only shelf additions and excludes historical reading changes on the profile" do
      sticker = StickerDefinition.create!(key: "users_spec_memorable", name: "기억나요")
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      changes = [
        BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :status_changed, metadata: { to_status: "finished" }),
        BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :status_cleared),
        BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :sticker_added, metadata: { sticker_definition_id: sticker.id, sticker_name: sticker.name }),
        BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :sticker_removed, metadata: { sticker_definition_id: sticker.id, sticker_name: sticker.name })
      ]
      sign_in viewer

      get user_path(profile_user)

      expect(page_text).to include("Profile User님이 책을 서재에 담았습니다.")
      changes.each { |activity| expect(response.body).not_to include(%(id="book_activity_#{activity.id}")) }
    end

    it "orders visible profile Jjaeks and BookActivity together by created_at" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      older_jjaek = profile_user.jjaeks.create!(
        content: "PROFILE_TIMELINE_OLD_JJAEK",
        visibility: :book_friends,
        created_at: 3.hours.ago
      )
      middle_activity = BookActivity.create!(
        user: profile_user,
        book: activity_book,
        bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book),
        action: :added_to_shelf,
        created_at: 2.hours.ago
      )
      newer_jjaek = profile_user.jjaeks.create!(
        content: "PROFILE_TIMELINE_NEW_JJAEK",
        visibility: :public_jjaek,
        created_at: 1.hour.ago
      )
      sign_in viewer

      get user_path(profile_user)

      newer_index = page_text.index(newer_jjaek.content)
      activity_index = page_text.index("Profile User님이 책을 서재에 담았습니다.")
      older_index = page_text.index(older_jjaek.content)

      expect(newer_index).to be < activity_index
      expect(activity_index).to be < older_index
    end

    it "shows a followed accepted book friend's BookActivity in the home feed" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      viewer.active_follows.create!(followee: profile_user)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      get root_path

      expect(response.body).not_to include("책 활동")
      expect(page_text).to include("Profile User님이 책을 서재에 담았습니다.")
    end

    it "does not show a profile-context form to unrelated users even when public jjaeks are visible" do
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).not_to include('name="jjaek[target_user_id]"')
    end

    it "does not show a profile-context form to follow-only users" do
      viewer.active_follows.create!(followee: profile_user)
      sign_in viewer

      get user_path(profile_user)

      expect(response.body).not_to include('name="jjaek[target_user_id]"')
    end

    it "rerenders the profile-context form when a profile-context jjaek is invalid" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      private_group = Group.create!(lifecycle_status: :active, group_admin: viewer, name: "Profile invitation", group_type: :private_group)
      sign_in viewer

      get user_path(profile_user)
      invitation_form = %(form[action="#{invite_group_group_memberships_path(private_group)}"])
      expect(Nokogiri::HTML(response.body).at_css(invitation_form)).to be_present

      expect {
        post jjaeks_path, params: {
          jjaek: {
            target_user_id: profile_user.id,
            content: "",
            visibility: :book_friends
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('name="jjaek[target_user_id]"')
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(invitation_form)).to be_present
      expect(page.at_css('input[name="jjaek[target_user_id]"]')["value"]).to eq(profile_user.id.to_s)
      form = page.at_css(%(form[action="#{jjaeks_path}"]))
      expect(form.text).to include(I18n.t("jjaeks.form.profile_conversation", name: profile_user.name))
      expect(form.css('[name="jjaek[visibility]"]')).to be_empty
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq("")
      expect(page.text).to include("내용을 입력해 주세요.")
    end

    it "keeps profile visibility, bookshelf summaries, relationships, and requotes after overlong input fails" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      friend_shelf = profile_user.bookshelves.create!(name: "Friends shelf", visibility: :book_friends)
      friend_entry = profile_user.bookshelf_entries.create!(bookshelf: friend_shelf, book: activity_book)
      friend_entry.user_book.update!(status: :finished)
      private_shelf = profile_user.bookshelves.create!(name: "Private shelf", visibility: :private)
      private_book = Book.create!(title: "PROFILE_EXCLUDED_PRIVATE_BOOK", authors_text: "Author")
      profile_user.bookshelf_entries.create!(bookshelf: private_shelf, book: private_book)
      BookActivity.create!(user: profile_user, book: activity_book, bookshelf_entry: profile_user.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      source = other_user.jjaeks.create!(content: "PROFILE_VISIBLE_SOURCE", visibility: :public_jjaek)
      visible_requote = profile_user.jjaeks.create!(quoted_jjaek: source, content: "PROFILE_VISIBLE_REQUOTE")
      create_legacy_book_requote(user: viewer, quoted_jjaek: profile_jjaek, book:, content: "PROFILE_COUNTED_REQUOTE")
      inaccessible_group = Group.create!(lifecycle_status: :active, group_admin: profile_user, name: "Inaccessible profile group", group_type: :private_group)
      excluded_jjaek = profile_user.jjaeks.create!(group: inaccessible_group, content: "PROFILE_EXCLUDED_GROUP")
      invitable_group = Group.create!(lifecycle_status: :active, group_admin: viewer, name: "Invitable", group_type: :private_group)
      invited_group = Group.create!(lifecycle_status: :active, group_admin: viewer, name: "Already invited", group_type: :private_group)
      invitation = invited_group.group_memberships.create!(user: profile_user, status: :invited)
      content = "PROFILE_FAILED_INPUT_".ljust(201, "a")
      sign_in viewer

      get user_path(profile_user)
      expect(response).to have_http_status(:ok)
      normal_page = Nokogiri::HTML(response.body)
      expect(normal_page.text).to include(profile_jjaek.content, profile_friend_jjaek.content, visible_requote.content, activity_book.title)
      expect(normal_page.at_css("[data-profile-books-summary] [data-reading-sticker]")["aria-label"]).to eq(profile_shelf_sticker.name)
      expect(normal_page.css("[data-bookshelf-entry-id]").map { |entry| entry["data-bookshelf-entry-id"] }).to contain_exactly(profile_entry.id.to_s, friend_entry.id.to_s)
      requote_link = %(a[href="#{jjaek_requotes_path(profile_jjaek, return_to: user_path(profile_user))}"])
      expect(normal_page.at_css(requote_link).text.strip).to eq(I18n.t("requotes.actions.view_count", count: 1))

      expect {
        post jjaeks_path, params: { jjaek: { target_user_id: profile_user.id, content:, visibility: :public_jjaek } }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.css("article").map(&:text)).to eq(normal_page.css("article").map(&:text))
      expect(page.css("[data-reading-sticker]").map { |icon| icon["aria-label"] }).to eq(normal_page.css("[data-reading-sticker]").map { |icon| icon["aria-label"] })
      expect(page.css("[data-bookshelf-entry-id]").map { |entry| entry["data-bookshelf-entry-id"] }).to eq(normal_page.css("[data-bookshelf-entry-id]").map { |entry| entry["data-bookshelf-entry-id"] })
      expect(page.at_css("#profile-header").text).to eq(normal_page.at_css("#profile-header").text)
      expect(page.css("#profile-header form").map { |form| form["action"] }).to eq(normal_page.css("#profile-header form").map { |form| form["action"] })
      expect(page.at_css(%(form[action="#{invite_group_group_memberships_path(invitable_group)}"]))).to be_present
      expect(page.at_css(%(form[action="#{revoke_group_group_membership_path(invited_group, invitation)}"]))).to be_present
      expect(page.at_css(%(a[href="#{user_library_path(profile_user)}"]))).to be_present
      expect(page.at_css(requote_link).text).to eq(normal_page.at_css(requote_link).text)
      expect(response.body).not_to include(profile_private_jjaek.content, excluded_jjaek.content, private_book.title)
      expect(page.at_css('input[name="jjaek[target_user_id]"]')["value"]).to eq(profile_user.id.to_s)
      form = page.at_css(%(form[action="#{jjaeks_path}"]))
      expect(form.text).to include(I18n.t("jjaeks.form.profile_conversation", name: profile_user.name))
      expect(form.css('[name="jjaek[visibility]"]')).to be_empty
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq(content)
      expect(page.text).to include("내용은 200자 이하로 입력해 주세요.")
    end

    it "does not create a profile-context jjaek when the viewer cannot write in that profile context" do
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            target_user_id: profile_user.id,
            content: "UNRELATED_PROFILE_CONTEXT_JJAEK",
            visibility: :book_friends
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to redirect_to(root_path)
    end

    it "creates a profile-context jjaek and returns to the home feed" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            target_user_id: profile_user.id,
            content: "PROFILE_CONTEXT_CREATED",
            visibility: :book_friends
          }
        }
      }.to change(Jjaek, :count).by(1)

      created_jjaek = Jjaek.last
      expect(created_jjaek.user).to eq(viewer)
      expect(created_jjaek.target_user).to eq(profile_user)
      expect(response).to redirect_to(root_path)
    end

    it "keeps profile conversations private to both participants despite forged visibility values" do
      BookFriendship.create!(requester: viewer, addressee: profile_user, status: :accepted)
      BookFriendship.create!(requester: other_user, addressee: viewer, status: :accepted)
      BookFriendship.create!(requester: other_user, addressee: profile_user, status: :accepted)
      other_user.active_follows.create!(followee: viewer)

      %i[private_jjaek public_jjaek].each do |visibility|
        content = "PRIVATE_PROFILE_CONTEXT_JJAEK_#{visibility}"
        sign_in viewer

        expect {
          post jjaeks_path, params: {
            jjaek: {
              target_user_id: profile_user.id,
              content: content,
              visibility: visibility
            }
          }
        }.to change(Jjaek, :count).by(1)

        created_jjaek = Jjaek.last
        expect(created_jjaek).to have_attributes(user: viewer, target_user: profile_user, visibility: "book_friends", content: content)
        expect(response).to redirect_to(root_path)
        sign_out viewer

        [ viewer, profile_user ].each do |participant|
          sign_in participant
          get jjaek_path(created_jjaek)
          expect(response).to have_http_status(:ok)
          expect(response.body).to include(content)
          sign_out participant
        end

        sign_in other_user
        get jjaek_path(created_jjaek)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
        expect(response.body).not_to include(content)
        [ root_path, user_path(viewer), user_path(profile_user) ].each do |path|
          get path
          expect(response).to have_http_status(:ok)
          expect(response.body).not_to include(content)
        end
        sign_out other_user
      end
    end

    it "does not reach persistence for an unknown target user" do
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            target_user_id: User.maximum(:id).to_i + 100,
            content: "UNKNOWN_TARGET_USER_CONTEXT_JJAEK",
            visibility: :book_friends
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:not_found)
    end
  end

  def page_text
    ActionView::Base.full_sanitizer.sanitize(response.body)
  end

  def expect_text_order(first_text, second_text)
    first_index = page_text.index(first_text)
    second_index = page_text.index(second_text)

    expect(first_index).to be_present
    expect(second_index).to be_present
    expect(first_index).to be < second_index
  end

  def create_profile_bookshelf_entry(user:, bookshelf_name:, visibility:, book_title:, status: nil, sticker_name: nil, color_key: "stone")
    bookshelf = user.bookshelves.create!(name: bookshelf_name, visibility: visibility, color_key: color_key)
    entry = create_bookshelf_entry(user: user, bookshelf: bookshelf, book_title: book_title, status: status)

    if sticker_name
      sticker = StickerDefinition.create!(key: "users_spec_#{sticker_name.downcase}", name: sticker_name)
      entry.user_book.sticker_definitions << sticker
    end

    [ bookshelf, entry ]
  end

  def create_bookshelf_entry(user:, bookshelf:, book_title:, status: nil, authors_text: "탭 테스트 저자")
    book = Book.create!(title: book_title, authors_text: authors_text)

    entry = user.bookshelf_entries.create!(book: book, bookshelf: bookshelf)
    entry.user_book.update!(status: status)
    entry
  end
end
