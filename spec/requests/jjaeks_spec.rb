require "rails_helper"

RSpec.describe "Jjaeks", type: :request do
  let(:viewer) { User.create!(name: "Reader", email: "jjaek-request-reader@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:original_author) { User.create!(name: "Original", email: "jjaek-request-original@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:book) { Book.create!(title: "ReJjaek request book", authors_text: "Author") }
  let(:friendship) { BookFriendship.create!(requester: viewer, addressee: original_author, status: :accepted) }
  let(:original) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE", visibility: :book_friends) }
  let(:requote) { create_legacy_book_requote(user: viewer, book:, content: "REQUEST_VIEWER_REQUOTE_BODY", quoted_jjaek: original, visibility: :private_jjaek) }

  before do
    friendship
  end

  it "preserves historical attachments and deletion snapshots after a form edit without exposing unified tombstone books" do
    sign_in viewer
    legacy = create_jjaek_with_books(user: viewer, books: [ book ], legacy_source_kind: "book", content: "Historical")
    legacy.comments.create!(user: viewer, content: "Keep historical discussion")
    quote = original_author.jjaeks.create!(quoted_jjaek: legacy, content: "Personal quote")
    original_links = legacy.jjaek_book_attachments.map(&:attributes)

    get edit_jjaek_path(legacy)
    selected_books = Nokogiri::HTML(response.body).css("#jjaek-attached-books input[name='selected_books[]']")
      .map { |input| input["value"] }
    expect(selected_books).to eq([ "", book.id.to_s ])
    patch jjaek_path(legacy), params: { selected_books:, jjaek: { edit_version: legacy.edit_version, content: "Edited historical" } }

    expect(response).to have_http_status(:see_other)
    expect(legacy.reload).to have_attributes(content: "Edited historical", legacy_source_kind: "book")
    expect(legacy.jjaek_book_attachments.map(&:attributes)).to eq(original_links)
    expect(legacy.jjaek_book_attachments.first).to be_visible_on_tombstone

    delete jjaek_path(legacy)
    expect(legacy.reload).to be_deleted
    expect(quote.reload).to have_attributes(quoted_jjaek_id: nil, quoted_source_kind: "book",
      quoted_source_author_name: nil, visibility: "private_jjaek")
    expect(quote.quoted_source_deleted_at).to eq(legacy.deleted_at)
    get jjaek_path(legacy)
    expect(Nokogiri::HTML(response.body).at_css("#jjaek_#{legacy.id}").text).to include(book.title)

    post jjaeks_path, params: { selected_books: [ book.id ], jjaek: { content: "Unified attachment" } }
    modern = viewer.jjaeks.find_by!(content: "Unified attachment")
    modern.comments.create!(user: viewer, content: "Keep unified discussion")
    modern.destroy_or_tombstone!
    get jjaek_path(modern)
    expect(Nokogiri::HTML(response.body).at_css("#jjaek_#{modern.id}").text).not_to include(book.title)
    expect(modern.reload.attached_books).to eq([ book ])
  end

  describe "POST /jjaeks" do
    it "creates a general jjaek without a book" do
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            content: "GENERAL_JJAEK_BODY",
            visibility: :public_jjaek
          }
        }
      }.to change(Jjaek, :count).by(1)

      created_jjaek = Jjaek.last
      expect(created_jjaek.attached_books).to be_empty
      expect(response).to redirect_to(jjaek_path(created_jjaek))
    end

    it "rerenders the home form when a general jjaek is invalid" do
      followed_friend = User.create!(name: "Followed friend", email: "jjaek-followed-friend@example.com", password: "password123!")
      BookFriendship.create!(requester: viewer, addressee: followed_friend, status: :accepted)
      viewer.active_follows.create!(followee: followed_friend)
      activity_book = Book.create!(title: "OWN_FAILURE_ACTIVITY", authors_text: "Author")
      BookActivity.create!(user: viewer, book: activity_book, bookshelf_entry: viewer.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      activity_book = Book.create!(title: "FOLLOWED_FAILURE_ACTIVITY", authors_text: "Author")
      BookActivity.create!(user: followed_friend, book: activity_book, bookshelf_entry: followed_friend.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      activity_book = Book.create!(title: "UNFOLLOWED_FAILURE_ACTIVITY", authors_text: "Author")
      BookActivity.create!(user: original_author, book: activity_book, bookshelf_entry: original_author.bookshelf_entries.find_or_create_by!(book: activity_book), action: :added_to_shelf)
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            content: "",
            visibility: :public_jjaek
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("textarea")
      expect(response.body).to include('name="jjaek[content]"')
      expect(response.body).to include("OWN_FAILURE_ACTIVITY", "FOLLOWED_FAILURE_ACTIVITY")
      expect(response.body).not_to include("UNFOLLOWED_FAILURE_ACTIVITY")
      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("내용을 입력해 주세요.")
      expect(page.text).not_to include("Content", "can't be blank")
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq("")
    end

    it "keeps the normal home feed and requote counts when overlong input fails" do
      viewer.active_follows.create!(followee: original_author)
      source = original_author.jjaeks.create!(content: "HOME_VISIBLE_SOURCE", visibility: :book_friends, created_at: 3.hours.ago)
      visible_requote = viewer.jjaeks.create!(quoted_jjaek: source, content: "HOME_VISIBLE_REQUOTE", visibility: :book_friends, created_at: 1.hour.ago)
      private_jjaek = original_author.jjaeks.create!(content: "HOME_EXCLUDED_PRIVATE", visibility: :private_jjaek)
      private_requote = original_author.jjaeks.create!(quoted_jjaek: source, content: "HOME_EXCLUDED_PRIVATE_REQUOTE", visibility: :private_jjaek)
      group = Group.create!(name: "Home excluded group", group_admin: original_author, group_type: :public_group, lifecycle_status: :active)
      group_jjaek = original_author.jjaeks.create!(group:, content: "HOME_EXCLUDED_GROUP")
      group_book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group:, content: "HOME_EXCLUDED_GROUP_BOOK")
      activity = BookActivity.create!(user: original_author, book:, bookshelf_entry: original_author.bookshelf_entries.find_or_create_by!(book: book), action: :added_to_shelf, created_at: 2.hours.ago)
      content = "HOME_FAILED_INPUT_".ljust(201, "a")
      sign_in viewer

      get root_path
      expect(response).to have_http_status(:ok)
      normal_page = Nokogiri::HTML(response.body)
      expect(normal_page.css("article[id^='jjaek_']").map { |article| article["id"] }).to eq([ "jjaek_#{visible_requote.id}", "jjaek_#{source.id}" ])
      expect(normal_page.text).to include(activity.book.title)
      requote_link = %(a[href="#{jjaek_requotes_path(source, return_to: root_path)}"])
      expect(normal_page.at_css(requote_link).text.strip).to eq(I18n.t("jjaeks.meta.requotes", count: 1))

      expect {
        post jjaeks_path, params: { jjaek: { content:, visibility: :private_jjaek } }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.css("article").map(&:text)).to eq(normal_page.css("article").map(&:text))
      expect(page.at_css(requote_link).text).to eq(normal_page.at_css(requote_link).text)
      expect(response.body).not_to include(private_jjaek.content, private_requote.content, group_jjaek.content, group_book_jjaek.content)
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq(content)
      expect(page.at_css('input[type="radio"][name="jjaek[visibility]"][checked]')["value"]).to eq("private_jjaek")
      expect(page.text).to include("내용은 200자 이하로 입력해 주세요.")
    end

    it "creates a book-linked jjaek from a shelf context" do
      viewer.bookshelf_entries.create!(book:)
      sign_in viewer

      expect {
        post jjaeks_path, params: { selected_books: [ book.id ], jjaek: { content: "BOOK_JJAEK_BODY", visibility: :public_jjaek } }
      }.to change(Jjaek, :count).by(1)

      created_jjaek = Jjaek.last
      expect(created_jjaek.attached_books).to eq([ book ])
      expect(response).to redirect_to(jjaek_path(created_jjaek))
    end

    it "rerenders the book page with only original book jjaeks when a book-linked jjaek is invalid" do
      entry = viewer.bookshelf_entries.create!(book:)
      target_bookshelf = viewer.bookshelves.create!(name: "실패 화면 선택 책장", visibility: :private)
      original_book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "VISIBLE_BOOK_ORIGINAL", visibility: :public_jjaek)
      hidden_requote = create_legacy_book_requote(user: viewer, book:, content: "HIDDEN_BOOK_REQUOTE", quoted_jjaek: original_book_jjaek, visibility: :private_jjaek)
      private_original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "PRIVATE_FAILURE_ORIGINAL", visibility: :private_jjaek)
      group = Group.create!(name: "실패 화면 동아리", group_admin: original_author, group_type: :public_group, lifecycle_status: :active)
      group_original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group:, content: "GROUP_FAILURE_ORIGINAL")
      submitted_content = "FAILED_BOOK_INPUT_".ljust(201, "a")
      invalid_jjaek = build_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: viewer, content: submitted_content, visibility: :book_friends)
      invalid_jjaek.valid?
      sign_in viewer

      get book_path(book)
      normal_page = Nokogiri::HTML(response.body)
      normal_timeline_ids = normal_page.css("article[id^='jjaek_']").map { |article| article["id"] }
      normal_bookshelf_ids = normal_page.css('input[name="bookshelf_id"][type="radio"]').map { |input| input["value"] }

      expect {
        post jjaeks_path, params: { selected_books: [ book.id ], book_context_id: book.id, jjaek: { content: submitted_content, visibility: :book_friends } }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(original_book_jjaek.content)
      expect(response.body).to include(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(response.body).not_to include(hidden_requote.content)
      expect(response.body).to include('name="jjaek[content]"')
      page = Nokogiri::HTML(response.body)
      expect(page.css("article[id^='jjaek_']").map { |article| article["id"] }).to eq(normal_timeline_ids)
      [ private_original, group_original ].each do |excluded|
        expect(page.at_css("article#jjaek_#{excluded.id}")).to be_nil
      end
      expect(page.css('input[name="bookshelf_id"][type="radio"]').map { |input| input["value"] }).to eq(normal_bookshelf_ids)
      expect(normal_bookshelf_ids).to contain_exactly(entry.bookshelf_id.to_s, target_bookshelf.id.to_s)
      expect(page.at_css('input[name="bookshelf_id"][checked]')["value"]).to eq(entry.bookshelf_id.to_s)
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq(submitted_content)
      expect(page.at_css('input[type="radio"][name="jjaek[visibility]"][checked]')["value"]).to eq("book_friends")
      expect(page.text).to include(invalid_jjaek.errors.full_messages.to_sentence)
      expect(page.text).to include("내용은 200자 이하로 입력해 주세요.")
      expect(page.text).not_to include("Content", "is too long")
    end

    it "shows a Korean blank-content error on the book page without losing the form" do
      viewer.bookshelf_entries.create!(book:)
      sign_in viewer

      expect {
        post jjaeks_path, params: { selected_books: [ book.id ], book_context_id: book.id, jjaek: { content: "", visibility: :book_friends } }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.text).to include("내용을 입력해 주세요.")
      expect(page.text).not_to include("Content", "can't be blank")
      expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq("")
      expect(page.at_css('input[type="radio"][name="jjaek[visibility]"][checked]')["value"]).to eq("book_friends")
    end

    it "creates an attached-book jjaek independently of shelf registration" do
      sign_in viewer
      expect {
        post jjaeks_path, params: { selected_books: [ book.id ], jjaek: { content: "NO_SHELF_DIRECT_BOOK_JJAEK" } }
      }.to change(Jjaek, :count).by(1)
      expect(Jjaek.last.attached_books).to eq([ book ])
      expect(viewer.bookshelf_entries).to be_empty
    end

    it "creates a requote from a visible original" do
      sign_in viewer
      original

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "REQUEST_NEW_REQUOTE_BODY",
            visibility: :private_jjaek
          }
        }
      }.to change(Jjaek, :count).by(1)

      created_jjaek = Jjaek.last
      expect(created_jjaek.quoted_jjaek).to eq(original)
      expect(created_jjaek.attached_books).to be_empty
      expect(response).to redirect_to(jjaek_path(created_jjaek))
    end

    it "redirects stale requote submissions without creating a regular jjaek" do
      hard_deleted_source = original_author.jjaeks.create!(content: "HARD_DELETED_REQUOTE_SOURCE")
      hard_deleted_source_id = hard_deleted_source.id
      hard_deleted_source.destroy!
      out_of_scope_source = original
      friendship.destroy!
      sign_in viewer
      jjaek_count = Jjaek.count
      notification_count = Notification.count

      post jjaeks_path, params: {
        jjaek: {
          quoted_jjaek_id: hard_deleted_source_id,
          content: "HARD_DELETED_SOURCE_REQUOTE",
          visibility: :public_jjaek
        }
      }
      hard_deleted_response = [ response.status, response.location, flash[:alert] ]

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.requote_source_unavailable"))
      expect(Jjaek.count).to eq(jjaek_count)
      expect(Notification.count).to eq(notification_count)

      post jjaeks_path, params: {
        jjaek: {
          quoted_jjaek_id: out_of_scope_source.id,
          content: "OUT_OF_SCOPE_SOURCE_REQUOTE",
          visibility: :public_jjaek
        }
      }

      expect([ response.status, response.location, flash[:alert] ]).to eq(hard_deleted_response)
      expect(Jjaek.count).to eq(jjaek_count)
      expect(Notification.count).to eq(notification_count)
      expect(Jjaek.where(content: %w[HARD_DELETED_SOURCE_REQUOTE OUT_OF_SCOPE_SOURCE_REQUOTE])).to be_empty
    end

    it "creates a personal requote from an active public group original for a non-member" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Public requote source", group_type: :public_group)
      group_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group:, content: "PUBLIC_GROUP_REQUOTE_SOURCE")
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: group_jjaek.id,
            content: "PUBLIC_GROUP_PERSONAL_REQUOTE",
            visibility: :public_jjaek
          }
        }
      }.to change(Jjaek, :count).by(1)

      created_jjaek = Jjaek.last
      expect(created_jjaek.group_id).to be_nil
      expect(created_jjaek.quoted_jjaek_id).to eq(group_jjaek.id)
    end

    it "rejects direct requote creation from approval and private group originals" do
      sign_in viewer

      %i[approval_group private_group].each do |group_type|
        group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Blocked #{group_type}", group_type:)
        group.group_memberships.create!(user: viewer, status: :active)
        group_jjaek = original_author.jjaeks.create!(group:, content: "BLOCKED_GROUP_REQUOTE_SOURCE")

        expect {
          post jjaeks_path, params: { jjaek: { quoted_jjaek_id: group_jjaek.id, content: "BLOCKED_REQUOTE" } }
        }.not_to change(Jjaek, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      end
    end

    it "rejects direct requote creation from an inactive public group original" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Inactive public source", group_type: :public_group)
      group.group_memberships.create!(user: viewer, status: :active)
      group_jjaek = original_author.jjaeks.create!(group:, content: "INACTIVE_GROUP_REQUOTE_SOURCE")
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in viewer

      expect {
        post jjaeks_path, params: { jjaek: { quoted_jjaek_id: group_jjaek.id, content: "BLOCKED_INACTIVE_REQUOTE" } }
      }.not_to change(Jjaek, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    end

    it "does not create a duplicate requote for the same user and original" do
      sign_in viewer
      requote

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "REQUEST_DUPLICATE_REQUOTE_BODY",
            visibility: :private_jjaek
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "creates a notification when writing a profile-context jjaek on another user's profile" do
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            target_user_id: original_author.id,
            content: "PROFILE_NOTIFICATION_BODY",
            visibility: :book_friends
          }
        }
      }.to change(Notification, :count).by(1)

      notification = Notification.last
      expect(notification).to be_profile_jjaek_created
      expect(notification.recipient).to eq(original_author)
      expect(notification.actor).to eq(viewer)
      expect(notification.notifiable).to eq(Jjaek.last)
    end

    it "redirects after creating a profile-context jjaek when its notification cannot be saved" do
      sign_in viewer
      allow(Notification).to receive(:find_or_create_by!).with(hash_including(action: :profile_jjaek_created))
        .and_raise(ActiveRecord::RecordNotSaved)
      allow(Rails.logger).to receive(:error).and_call_original

      expect {
        post jjaeks_path, params: {
          jjaek: { target_user_id: original_author.id, content: "Saved profile jjaek", visibility: :book_friends }
        }
      }.to change(viewer.jjaeks, :count).by(1)

      saved = viewer.jjaeks.find_by!(target_user: original_author, content: "Saved profile jjaek")
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(I18n.t("jjaeks.notices.created"))
      expect(Notification.where(notifiable: saved)).to be_empty
      expect(Rails.logger).to have_received(:error)
        .with("Content notification persistence failed action=profile_jjaek_created notifiable_id=#{saved.id} error=ActiveRecord::RecordNotSaved").once
    end

    it "does not create a self-targeted profile-context jjaek or notification" do
      sign_in viewer
      jjaek_count = Jjaek.count
      notification_count = Notification.count

      post jjaeks_path, params: {
        jjaek: {
          target_user_id: viewer.id,
          content: "SELF_PROFILE_NOTIFICATION_BODY",
          visibility: :private_jjaek
        }
      }

      expect(Jjaek.count).to eq(jjaek_count)
      expect(Notification.count).to eq(notification_count)
      expect(response).to redirect_to(root_path)
    end

    it "creates a notification when another user requotes your jjaek" do
      sign_in viewer
      original

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "REQUEST_NEW_REQUOTE_BODY",
            visibility: :book_friends
          }
        }
      }.to change(Notification, :count).by(1)

      notification = Notification.last
      expect(notification).to be_requote_created
      expect(notification.recipient).to eq(original_author)
      expect(notification.actor).to eq(viewer)
      expect(notification.notifiable).to eq(Jjaek.last)
    end

    it "acknowledges a composer requote when its notification cannot be saved" do
      sign_in viewer
      original
      allow(Notification).to receive(:find_or_create_by!).with(hash_including(action: :requote_created))
        .and_raise(ActiveRecord::StatementInvalid, "Notification database error")
      allow(Rails.logger).to receive(:error).and_call_original

      expect {
        post jjaeks_path, params: { jjaek: { quoted_jjaek_id: original.id, content: "Saved requote", visibility: :book_friends } },
          headers: { "X-Jjaek-Composer" => "true", "Accept" => "text/vnd.turbo-stream.html, text/html" }
      }.to change(viewer.jjaeks, :count).by(1)

      saved = viewer.jjaeks.find_by!(quoted_jjaek: original, content: "Saved requote")
      expect(response).to have_http_status(:no_content)
      expect(response.headers["X-Jjaek-Saved-Location"]).to eq(jjaek_path(saved))
      expect(flash[:notice]).to eq(I18n.t("jjaeks.notices.created"))
      expect(Notification.where(notifiable: saved)).to be_empty
      expect(Rails.logger).to have_received(:error)
        .with("Content notification persistence failed action=requote_created notifiable_id=#{saved.id} error=ActiveRecord::StatementInvalid").once
    end

    it "does not create a notification when requoting your own jjaek" do
      own_original = viewer.jjaeks.create!(content: "OWN_REQUOTE_SOURCE", visibility: :public_jjaek)
      sign_in viewer

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: own_original.id,
            content: "SELF_REQUOTE_NOTIFICATION_BODY",
            visibility: :public_jjaek
          }
        }
      }.not_to change(Notification, :count)
    end

    it "does not create a notification for a requote the recipient cannot see" do
      sign_in viewer
      original

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "PRIVATE_REQUOTE_NOTIFICATION_BODY",
            visibility: :private_jjaek
          }
        }
      }.not_to change(Notification, :count)
    end

    it "rerenders the new requote form when a requote is invalid" do
      sign_in viewer
      original
      expect(Notification).not_to receive(:find_or_create_by!)

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "",
            visibility: :private_jjaek
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("ReJjaek request book")
      expect(response.body).to include("Author")
      expect(response.body).to include("REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE")
    end

    it "shows a domain error when a requote visibility is broader than the original" do
      sign_in viewer
      original

      expect {
        post jjaeks_path, params: {
          jjaek: {
            quoted_jjaek_id: original.id,
            content: "REQUEST_TOO_PUBLIC_REQUOTE_BODY",
            visibility: :public_jjaek
          }
        }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("activerecord.errors.models.jjaek.attributes.visibility.cannot_exceed_quoted_visibility"))
    end
  end

  describe "editing Jjaeks" do
    it "redirects a stale edit page with the generic Jjaek alert" do
      stale_jjaek = viewer.jjaeks.create!(content: "STALE_EDIT_SOURCE")
      stale_jjaek_id = stale_jjaek.id
      stale_jjaek.destroy!
      sign_in viewer

      get edit_jjaek_path(stale_jjaek_id)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
    end

    it "redirects a stale update without changing Jjaeks or notifications" do
      stale_jjaek = viewer.jjaeks.create!(content: "STALE_UPDATE_SOURCE")
      stale_jjaek_id = stale_jjaek.id
      stale_jjaek.destroy!
      sign_in viewer
      jjaek_count = Jjaek.count
      jjaek_state = Jjaek.order(:id).pluck(:id, :content, :visibility, :updated_at)
      notification_count = Notification.count

      patch jjaek_path(stale_jjaek_id), params: {
        jjaek: { content: "SHOULD_NOT_BE_CREATED", visibility: :public_jjaek }
      }

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
      expect(Jjaek.count).to eq(jjaek_count)
      expect(Jjaek.order(:id).pluck(:id, :content, :visibility, :updated_at)).to eq(jjaek_state)
      expect(Jjaek.exists?(stale_jjaek_id)).to be(false)
      expect(Notification.count).to eq(notification_count)
    end

    it "keeps Pundit authorization for visible Jjaeks owned by another user" do
      visible_jjaek = original_author.jjaeks.create!(content: "VISIBLE_UNEDITABLE_TARGET")
      sign_in viewer

      get edit_jjaek_path(visible_jjaek)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))

      patch jjaek_path(visible_jjaek), params: { jjaek: { edit_version: visible_jjaek.edit_version, content: "UNAUTHORIZED_UPDATE" } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(visible_jjaek.reload.content).to eq("VISIBLE_UNEDITABLE_TARGET")
    end

    it "updates an editable live Jjaek normally" do
      editable_jjaek = viewer.jjaeks.create!(content: "BEFORE_NORMAL_UPDATE")
      sign_in viewer

      patch jjaek_path(editable_jjaek), params: {
        jjaek: { edit_version: editable_jjaek.edit_version, content: "AFTER_NORMAL_UPDATE", visibility: :book_friends }
      }

      expect(response).to redirect_to(jjaek_path(editable_jjaek))
      expect(editable_jjaek.reload).to have_attributes(
        content: "AFTER_NORMAL_UPDATE",
        visibility: "book_friends"
      )
    end
  end

  describe "destroying Jjaeks" do
    it "redirects a stale hard-deleted Jjaek without changing other records" do
      remaining_jjaek = viewer.jjaeks.create!(content: "REMAINING_JJAEK")
      stale_jjaek = viewer.jjaeks.create!(content: "STALE_DESTROY_SOURCE")
      stale_jjaek_id = stale_jjaek.id
      stale_jjaek.destroy!
      sign_in viewer
      jjaek_count = Jjaek.count
      like_count = Like.count
      comment_count = Comment.count
      notification_count = Notification.count
      jjaek_state = Jjaek.order(:id).pluck(:id, :content, :deleted_at, :updated_at)

      delete jjaek_path(stale_jjaek_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
      expect(Jjaek.count).to eq(jjaek_count)
      expect(Like.count).to eq(like_count)
      expect(Comment.count).to eq(comment_count)
      expect(Notification.count).to eq(notification_count)
      expect(Jjaek.order(:id).pluck(:id, :content, :deleted_at, :updated_at)).to eq(jjaek_state)
      expect(remaining_jjaek.reload.content).to eq("REMAINING_JJAEK")
    end

    it "keeps Pundit authorization for another user's live Jjaek" do
      other_jjaek = original_author.jjaeks.create!(content: "OTHER_LIVE_JJAEK")
      updated_at = other_jjaek.updated_at
      sign_in viewer

      delete jjaek_path(other_jjaek)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(flash[:alert]).not_to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
      expect(other_jjaek.reload.content).to eq("OTHER_LIVE_JJAEK")
      expect(other_jjaek.updated_at).to eq(updated_at)
    end

    it "keeps Pundit authorization for an existing deleted tombstone" do
      tombstone = viewer.jjaeks.create!(content: "BEFORE_TOMBSTONE")
      preserved_comment = tombstone.comments.create!(user: original_author, content: "PRESERVED_COMMENT")
      tombstone.destroy_or_tombstone!
      tombstone.reload
      tombstone_state = tombstone.attributes.slice("content", "deleted_at", "updated_at")
      sign_in viewer
      jjaek_count = Jjaek.count
      comment_count = Comment.count

      delete jjaek_path(tombstone)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(flash[:alert]).not_to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
      expect(tombstone.reload).to be_deleted
      expect(tombstone.attributes.slice("content", "deleted_at", "updated_at")).to eq(tombstone_state)
      expect(Comment.exists?(preserved_comment.id)).to be(true)
      expect(Jjaek.count).to eq(jjaek_count)
      expect(Comment.count).to eq(comment_count)
    end

    it "hard-deletes a live own Jjaek without comments" do
      own_jjaek = viewer.jjaeks.create!(content: "LIVE_DESTROY_SOURCE")
      own_jjaek_id = own_jjaek.id
      sign_in viewer

      expect {
        delete jjaek_path(own_jjaek)
      }.to change(Jjaek, :count).by(-1)

      expect(Jjaek.exists?(own_jjaek_id)).to be(false)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(I18n.t("jjaeks.notices.destroyed"))
    end
  end

  describe "GET /jjaeks/:id" do
    it "redirects an inaccessible personal Jjaek detail to home with a generic alert" do
      inaccessible_jjaek = original_author.jjaeks.create!(content: "INACCESSIBLE_PERSONAL_DETAIL", visibility: :private_jjaek)
      sign_in viewer

      get jjaek_path(inaccessible_jjaek)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
      expect(response.body).not_to include("INACCESSIBLE_PERSONAL_DETAIL")
    end

    it "keeps missing and inaccessible Group Jjaek show requests as not found" do
      private_group = Group.create!(
        lifecycle_status: :active,
        group_admin: original_author,
        name: "Inaccessible show group",
        group_type: :private_group
      )
      inaccessible_jjaek = original_author.jjaeks.create!(group: private_group, content: "INACCESSIBLE_SHOW_TARGET")
      missing_jjaek_id = Jjaek.maximum(:id).to_i + 1
      sign_in viewer

      get jjaek_path(missing_jjaek_id)
      expect(response).to have_http_status(:not_found)

      sign_in viewer
      get jjaek_path(inaccessible_jjaek)
      expect(response).to have_http_status(:not_found)
    end

    it "shows the requote action on an active public group original for a non-member" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Public detail source", group_type: :public_group)
      group_jjaek = original_author.jjaeks.create!(group:, content: "PUBLIC_GROUP_DETAIL_SOURCE")
      sign_in viewer

      get jjaek_path(group_jjaek)

      expect(response.body).to include(new_jjaek_path(quoted_jjaek_id: group_jjaek.id))
    end

    it "does not show the requote action on approval, private, or inactive group originals" do
      sign_in viewer

      %i[approval_group private_group].each do |group_type|
        group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Hidden #{group_type}", group_type:)
        group.group_memberships.create!(user: viewer, status: :active)
        group_jjaek = original_author.jjaeks.create!(group:, content: "HIDDEN_GROUP_REQUOTE_ACTION")

        get jjaek_path(group_jjaek)
        links = Nokogiri::HTML(response.body).css("a").map { |link| link["href"] }
        expect(links).not_to include(new_jjaek_path(quoted_jjaek_id: group_jjaek.id))
        expect(links).to include(
          new_group_jjaek_path(
            group,
            quoted_jjaek_id: group_jjaek.id,
            return_to: jjaek_path(group_jjaek)
          )
        )
      end

      inactive_group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Hidden inactive", group_type: :public_group)
      inactive_group.group_memberships.create!(user: viewer, status: :active)
      inactive_jjaek = original_author.jjaeks.create!(group: inactive_group, content: "HIDDEN_INACTIVE_REQUOTE_ACTION")
      viewer.jjaeks.create!(quoted_jjaek: inactive_jjaek, content: "EXISTING_INACTIVE_SOURCE_REQUOTE")
      inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)

      get jjaek_path(inactive_jjaek)
      links = Nokogiri::HTML(response.body).css("a").map { |link| link["href"] }
      expect(links).not_to include(
        a_string_starting_with(new_jjaek_path(quoted_jjaek_id: inactive_jjaek.id))
      )
      expect(links).not_to include(
        a_string_starting_with(new_group_jjaek_path(inactive_group))
       )
      expect(response.body).to include(jjaek_requotes_path(inactive_jjaek))
    end

    it "hides a public group requote after a non-member loses source access" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Source access loss", group_type: :public_group)
      group_jjaek = original_author.jjaeks.create!(group:, content: "GROUP_SOURCE_BEFORE_INACTIVE")
      group_requote = viewer.jjaeks.create!(quoted_jjaek: group_jjaek, content: "GROUP_REQUOTE_AFTER_INACTIVE")
      observer = User.create!(name: "Observer", email: "group-requote-observer@example.com", password: "password123!", password_confirmation: "password123!")
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in observer

      get jjaek_path(group_requote)

      expect(response).to redirect_to(root_path)
    end

    it "lets a global admin directly inspect private personal and inactive private Group Jjaeks" do
      admin = User.create!(name: "Admin", email: "direct-show-admin@example.com", password: "password123!", global_admin: true)
      private_jjaek = original_author.jjaeks.create!(content: "ADMIN_PRIVATE_DIRECT_SHOW", visibility: :private_jjaek)
      private_group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Admin private group", group_type: :private_group)
      group_jjaek = original_author.jjaeks.create!(group: private_group, content: "ADMIN_GROUP_DIRECT_SHOW")
      private_group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in admin

      get jjaek_path(private_jjaek)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(private_jjaek.content)

      get jjaek_path(group_jjaek)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(group_jjaek.content)
    end

    it "renders the edit page for a general jjaek without requiring a book" do
      general_jjaek = viewer.jjaeks.create!(content: "GENERAL_EDIT_BODY", visibility: :public_jjaek)
      sign_in viewer

      get edit_jjaek_path(general_jjaek)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("GENERAL_EDIT_BODY")
    end

    it "keeps a card's edit and delete controls together on narrow layouts" do
      own_jjaek = viewer.jjaeks.create!(content: "MOBILE_CARD_CONTROLS", visibility: :public_jjaek)
      sign_in viewer

      get jjaek_path(own_jjaek)

      card = Nokogiri::HTML(response.body).at_css("#jjaek_#{own_jjaek.id}")
      edit_link = card.at_css(%(a[href^="#{edit_jjaek_path(own_jjaek)}"]))
      delete_form = card.at_css(%(form[action^="#{jjaek_path(own_jjaek)}"]))
      expect(edit_link["class"]).to include("whitespace-nowrap", "shrink-0")
      expect(delete_form["class"]).to include("shrink-0")
      expect(delete_form.at_css("button")["class"]).to include("whitespace-nowrap")
    end

    it "shows the quoted original when editing a requote" do
      sign_in viewer

      get edit_jjaek_path(requote)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE")
      expect(response.body).to include(original_author.name)
    end

    it "shows a requote entry on a visible jjaek detail page" do
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include("user_profile_")
      expect(response.body).to include("_128")
      expect(response.body).to include(%(alt="#{original_author.name}"))
      expect(response.body).to include(new_jjaek_path(quoted_jjaek_id: original.id))
      expect(response.body).to include(I18n.t("jjaeks.actions.requote"))

      get new_jjaek_path(quoted_jjaek_id: original.id)

      page = Nokogiri::HTML(response.body)
      form = page.at_css("#jjaek-publish-form")
      expect(form["action"]).to eq(jjaeks_path)
      expect(form.at_css("input[name='jjaek[quoted_jjaek_id]']")["value"]).to eq(original.id.to_s)
      expect(page.at_css("button[type='submit'][form='#{form['id']}']").text).to eq(I18n.t("jjaeks.actions.publish_short"))
    end

    it "does not show a requote entry after the viewer has already requoted the original" do
      requote
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).not_to include(new_jjaek_path(quoted_jjaek_id: original.id))
    end

    it "shows a requote entry when only another user has requoted the original" do
      other_requoter = User.create!(name: "Other Requoter", email: "other-requoter@example.com", password: "password123!", password_confirmation: "password123!")
      BookFriendship.create!(requester: other_requoter, addressee: original_author, status: :accepted)
      create_legacy_book_requote(user: other_requoter, book:, content: "OTHER_USER_REQUOTE_BODY", quoted_jjaek: original, visibility: :private_jjaek)
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include(new_jjaek_path(quoted_jjaek_id: original.id))
    end

    it "shows the book requote context label on the detail page" do
      sign_in viewer

      get jjaek_path(requote)

      expect(response.body).to include(viewer.name)
      expect(response.body).to include(user_path(viewer))
      expect(response.body).to include(original_author.name)
      expect(response.body).to include(user_path(original_author))
      expect(response.body).to include("ReJjaek request book")
      expect(response.body).to include("Author")
      expect(response.body).to include("user_profile_")
      expect(response.body).to include(%(alt="#{original_author.name}"))
      expect(response.body).to include("님의 짹을 다시짹")
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{requote.id}")
      expect(card.text).to include("#{viewer.name}님이 #{original_author.name}님의 짹을 다시짹")
      thumbnail = card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")
      expect(thumbnail).to be_present
      expect(thumbnail["alt"]).to eq(original_author.name)
    end

    it "shows the general requote context label on the detail page" do
      general_original = original_author.jjaeks.create!(content: "REQUEST_ORIGINAL_GENERAL_SOURCE", visibility: :book_friends)
      general_requote = viewer.jjaeks.create!(content: "REQUEST_VIEWER_GENERAL_REQUOTE_BODY", quoted_jjaek: general_original, visibility: :private_jjaek)
      sign_in viewer

      get jjaek_path(general_requote)

      expect(response.body).to include("REQUEST_VIEWER_GENERAL_REQUOTE_BODY")
      expect(response.body).to include("REQUEST_ORIGINAL_GENERAL_SOURCE")
      expect(response.body).to include("님의 짹을 다시짹")
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{general_requote.id}")
      expect(card.text).to include("#{viewer.name}님이 #{original_author.name}님의 짹을 다시짹")
      thumbnail = card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")
      expect(thumbnail).to be_present
      expect(thumbnail["alt"]).to eq(original_author.name)
    end

    it "links the source group on home, profile, and detail cards for a general requote" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "General source group", group_type: :public_group)
      source = original_author.jjaeks.create!(group:, content: "GROUP_GENERAL_SOURCE")
      personal_requote = viewer.jjaeks.create!(quoted_jjaek: source, content: "PERSONAL_GENERAL_REQUOTE")
      sign_in viewer

      [ root_path, user_path(viewer), jjaek_path(personal_requote) ].each do |path|
        get path

        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{personal_requote.id}")
        expect(card).to be_present
        expect(card.text).to include("#{group.name}에 올라온")
        expect(card.text).to include("님의 짹을 다시짹")
        expect(card.at_css("a[href='#{group_path(group)}']")).to be_present
        expect(card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")).to be_present
      end

      source.destroy!
      get jjaek_path(personal_requote.reload)

      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{personal_requote.id}")
      expect(card.text).not_to include(group.name)
      expect(card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")).to be_nil
      expect(card.at_css("a[href='#{group_path(group)}']")).to be_nil
      expect(card.text).to include(I18n.t("jjaeks.labels.deleted_quoted_source"))
    end

    it "links the source group on home, profile, and detail cards for a book requote" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Book source group", group_type: :public_group)
      source = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group:, content: "GROUP_BOOK_SOURCE")
      personal_requote = viewer.jjaeks.create!(quoted_jjaek: source, content: "PERSONAL_BOOK_REQUOTE")
      sign_in viewer

      [ root_path, user_path(viewer), jjaek_path(personal_requote) ].each do |path|
        get path

        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{personal_requote.id}")
        expect(card).to be_present
        expect(card.text).to include("#{group.name}에 올라온")
        expect(card.text).to include("님의 짹을 다시짹")
        expect(card.at_css("a[href='#{group_path(group)}']")).to be_present
        expect(card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")).to be_present
      end
    end

    it "shows only creation times after unrelated updates, including the quoted source" do
      viewer.active_follows.create!(followee: original_author)
      [ original, requote ].each { |post| post.update_column(:updated_at, post.created_at + 1.day) }
      sign_in viewer

      [ [ root_path, [ original, requote ] ], [ user_path(original_author), [ original ] ],
       [ user_path(viewer), [ requote ] ], [ book_path(book), [ original ] ],
       [ jjaek_path(original), [ original ] ], [ jjaek_path(requote), [ requote ] ] ].each do |path, posts|
        get path
        page = Nokogiri::HTML(response.body)
        posts.each do |post|
          card = page.at_css("article#jjaek_#{post.id}")
          expect(card).to be_present
          expected = [ I18n.t("jjaeks.meta.created_at", time: I18n.l(post.created_at, format: :short)) ]
          expected << I18n.t("jjaeks.meta.created_at", time: I18n.l(original.created_at, format: :short)) if post.requote?
          expect(card.css("time").map(&:text)).to eq(expected)
        end
      end
    end

    it "shows only the latest edit on feed cards and both source times inside a requote" do
      viewer.active_follows.create!(followee: original_author)
      [ original, requote ].each { |post| post.update!(content: "#{post.content}_EDITED") }
      sign_in viewer

      [ [ root_path, [ original, requote ] ], [ user_path(original_author), [ original ] ],
       [ user_path(viewer), [ requote ] ], [ book_path(book), [ original ] ] ].each do |path, posts|
        get path
        page = Nokogiri::HTML(response.body)
        posts.each do |post|
          card = page.at_css("article#jjaek_#{post.id}")
          expect(card).to be_present
          expected = [ I18n.t("jjaeks.meta.edited_at", time: I18n.l(post.content_edited_at, format: :short)) ]
          if post.requote?
            expected << I18n.t("jjaeks.meta.created_at", time: I18n.l(original.created_at, format: :short))
            expected << I18n.t("jjaeks.meta.edited_at", time: I18n.l(original.content_edited_at, format: :short))
          end
          expect(card.css("time").map(&:text)).to eq(expected)
        end
      end
    end

    it "shows written and edited timestamps on both original and requote detail pages" do
      sign_in viewer
      [ original, requote ].each do |post|
        post.update!(content: "#{post.content}_EDITED")
        get jjaek_path(post)

        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{post.id}")
        expect(card.css("time").first(2).map(&:text)).to eq([
          I18n.t("jjaeks.meta.created_at", time: I18n.l(post.created_at, format: :short)),
          I18n.t("jjaeks.meta.edited_at", time: I18n.l(post.content_edited_at, format: :short))
        ])
      end
    end

    it "renders a stable comments panel target" do
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include(%(id="comments_panel_jjaek_#{original.id}"))
      expect(response.body).to include(%(id="comment_action_jjaek_#{original.id}"))
      expect(response.body).to include(%(href="/jjaeks/#{original.id}#comments_panel_jjaek_#{original.id}"))
      expect(response.body).not_to include(%(id="comments_panel_home_jjaek_#{original.id}"))
      expect(response.body).not_to include(%(href="/jjaeks/#{original.id}/comments"))
    end

    it "links to the standalone list once from the detail card when only viewing is available" do
      requote
      sign_in viewer

      get jjaek_path(original)

      page = Nokogiri::HTML(response.body)
      links = page.css("a[href='#{jjaek_requotes_path(original)}']")
      expect(links.map { |link| link.text.strip }).to eq([ I18n.t("jjaeks.meta.requotes", count: 1) ])
      link = links.first
      expect(link.ancestors("article").first["id"]).to eq("jjaek_#{original.id}")
      expect(link.ancestors("details")).to be_empty
      expect(link["data-turbo-stream"]).to be_nil
      expect(page.at_css("#requotes_panel_jjaek_#{original.id}")).to be_nil
    end

    it "shows the latest quoted original with its edited timestamp" do
      original.update_columns(content: "REQUEST_UPDATED_ORIGINAL_SOURCE", content_edited_at: original.created_at + 2.minutes)
      sign_in viewer

      get jjaek_path(requote)

      expect(response.body).to include("REQUEST_UPDATED_ORIGINAL_SOURCE")
      expect(response.body).to include(I18n.t("jjaeks.meta.created_at", time: I18n.l(original.created_at, format: :short)))
      expect(response.body).to include(I18n.t("jjaeks.meta.edited_at", time: I18n.l(original.content_edited_at, format: :short)))
    end

    it "keeps a deleted personal source's group share and shows only a generic source notice" do
      group = Group.create!(lifecycle_status: :active, group_admin: viewer, name: "Shared readers", group_type: :public_group)
      source = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "DELETED_PERSONAL_SOURCE")
      share = viewer.jjaeks.create!(group:, content: "INDEPENDENT_GROUP_OPINION", quoted_jjaek: source)
      comment = share.comments.create!(user: original_author, content: "INDEPENDENT_GROUP_COMMENT")
      share.likes.create!(user: original_author)
      source.destroy!
      share.reload
      sign_in viewer

      [ jjaek_path(share), group_path(group), user_path(viewer) ].each do |path|
        get path

        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{share.id}")
        expect(card).to be_present
        expect(card.text).to include(share.content, I18n.t("jjaeks.labels.deleted_quoted_source"))
        expect(card.text).not_to include(source.content, source.user.name, book.title)
        expect(card.at_css(%(a[href="#{jjaek_path(source)}"]))).to be_nil
      end

      expect(share.quoted_source_author_name).to be_nil
      expect(share.quoted_source_kind).to be_nil
      expect(share.likes.count).to eq(1)
      get jjaek_path(share)
      expect(response.body).to include(comment.content)

      expect {
        post jjaek_comments_path(share), params: { comment: { content: "CONTINUED_GROUP_DISCUSSION" } }
      }.to change(share.comments, :count).by(1)
      expect { post jjaek_like_path(share) }.to change(share.likes, :count).by(1)

      group.update!(operation_suspended_at: Time.current)
      expect {
        post jjaek_comments_path(share), params: { comment: { content: "BLOCKED_GROUP_COMMENT" } }
      }.not_to change(share.comments, :count)
      expect { post jjaek_like_path(share) }.not_to change(share.likes, :count)

      # Older group rows may already contain personal-requote snapshots.
      share.update_columns(
        quoted_source_author_name: "OLD_SOURCE_NAME",
        quoted_source_kind: "book",
        visibility: Jjaek.visibilities[:private_jjaek]
      )
      get jjaek_path(share)
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{share.id}")
      expect(card).to be_present
      expect(card.text).not_to include("OLD_SOURCE_NAME")
    end

    it "keeps a tombstoned same-group quote readable only to current Group readers" do
      group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "Private readers", group_type: :private_group)
      membership = group.group_memberships.create!(user: viewer, status: :active)
      source = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group:, content: "DELETED_PRIVATE_SOURCE")
      quote = viewer.jjaeks.create!(group:, content: "PRIVATE_GROUP_DISCUSSION", quoted_jjaek: source)
      source.comments.create!(user: viewer, content: "Keeps source tombstone")
      source.destroy_or_tombstone!
      sign_in viewer

      [ jjaek_path(quote), group_path(group), user_path(viewer) ].each do |path|
        get path
        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{quote.id}")
        expect(card).to be_present
        expect(card.text).to include(quote.content, I18n.t("jjaeks.labels.deleted_quoted_source"))
        expect(card.text).not_to include(source.user.name, book.title, "DELETED_PRIVATE_SOURCE")
      end

      membership.destroy!
      get jjaek_path(quote)
      expect(response).to have_http_status(:not_found)

      get user_path(viewer)
      expect(response.body).not_to include("PRIVATE_GROUP_DISCUSSION")
    end

    it "does not reveal a hidden source through a hidden requote's card or header" do
      admin = User.create!(name: "Admin", email: "hidden-source-card-admin@example.com", password: "password123!", global_admin: true)
      source_group = Group.create!(lifecycle_status: :active, group_admin: original_author, name: "SECRET_SOURCE_GROUP", group_type: :public_group)
      source = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, group: source_group, content: "SECRET_SOURCE_BODY")
      personal_requote = viewer.jjaeks.create!(content: "MY_REQUOTE_OPINION", quoted_jjaek: source)
      Jjaeks::Hide.new(source, actor: admin, public_reason: "other").call!

      sign_in viewer
      get edit_jjaek_path(personal_requote)
      expect(response.body).to include("MY_REQUOTE_OPINION")
      expect(response.body).not_to include("SECRET_SOURCE_BODY", "SECRET_SOURCE_GROUP", original_author.name, book.title)

      Jjaeks::Hide.new(personal_requote, actor: admin, public_reason: "other").call!

      [ viewer, admin ].each do |reader|
        sign_in reader
        get jjaek_path(personal_requote)

        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{personal_requote.id}")
        expect(card).to be_present
        expect(card.text).to include("MY_REQUOTE_OPINION")
        expect(card.text).not_to include("SECRET_SOURCE_BODY", "SECRET_SOURCE_GROUP", original_author.name, book.title)
        expect(card.at_css(%(a[href="#{group_path(source_group)}"]))).to be_nil
      end

      Jjaeks::Restore.new(source, expected_action_id: source.current_hide_action&.id, actor: admin, public_reason: "Restored").call!
      sign_in admin
      get jjaek_path(personal_requote)
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{personal_requote.id}")
      expect(card.text).to include("SECRET_SOURCE_BODY", "SECRET_SOURCE_GROUP")
    end

    it "hides and restores a group share with its source without exposing the source in inspection views" do
      admin = User.create!(name: "Admin", email: "hidden-group-share-admin@example.com", password: "password123!", global_admin: true)
      group = Group.create!(lifecycle_status: :active, group_admin: viewer, name: "Destination readers", group_type: :public_group)
      source = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "HIDDEN_PERSONAL_SOURCE")
      share = viewer.jjaeks.create!(group:, content: "GROUP_SHARE_OPINION", quoted_jjaek: source)
      Jjaeks::Hide.new(source, actor: admin, public_reason: "other").call!
      sign_in viewer

      get jjaek_path(share)
      expect(response).to have_http_status(:not_found)
      [ group_path(group), user_path(viewer) ].each do |path|
        get path
        expect(Nokogiri::HTML(response.body).at_css("article#jjaek_#{share.id}")).to be_nil
      end

      Jjaeks::Hide.new(share, actor: admin, public_reason: "other").call!
      [ viewer, admin ].each do |reader|
        sign_in reader
        get jjaek_path(share)
        card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{share.id}")
        expect(card).to be_present
        expect(card.text).to include("GROUP_SHARE_OPINION", group.name)
        expect(card.text).not_to include("HIDDEN_PERSONAL_SOURCE", original_author.name, book.title)
        expect(card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")).to be_nil
      end

      Jjaeks::Restore.new(source, expected_action_id: source.current_hide_action&.id, actor: admin, public_reason: "Restored").call!
      Jjaeks::Restore.new(share, expected_action_id: share.current_hide_action&.id, actor: admin, public_reason: "Restored").call!
      sign_in viewer
      get jjaek_path(share)
      expect(response.body).to include("HIDDEN_PERSONAL_SOURCE")
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{share.id}")
      expect(card.at_css("a[href='#{user_path(original_author)}'] img.h-5.w-5")).to be_present
      expect(share.reload.quoted_jjaek_id).to eq(source.id)
      expect(ModerationAction.where(target: source).count).to eq(2)
    end


    it "shows a deleted book jjaek shell without its original body or interaction forms" do
      original.comments.create!(user: viewer, content: "PRESERVED_DELETED_COMMENT")
      original.destroy_or_tombstone!
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).not_to include("REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE")
      expect(response.body).to include(I18n.t("jjaeks.labels.deleted"), book.title, "PRESERVED_DELETED_COMMENT")
      expect(response.body).to include(I18n.t("jjaeks.meta.deleted_at", time: I18n.l(original.deleted_at, format: :short)))
      expect(response.body).not_to include(%(action="#{jjaek_like_path(original)}"))
      expect(response.body).not_to include(new_jjaek_path(quoted_jjaek_id: original.id))
      expect(response.body).not_to include(%(action="#{jjaek_comments_path(original)}"))
    end

    it "does not restore a removed book attachment on a deleted book jjaek shell" do
      expect(original.update_attached_books(books: [])).to be(true)
      original.comments.create!(user: viewer, content: "PRESERVED_WITHOUT_BOOK")
      original.destroy_or_tombstone!
      sign_in viewer

      get jjaek_path(original)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("jjaeks.labels.deleted"), "PRESERVED_WITHOUT_BOOK")
      expect(response.body).not_to include(book.title)
      expect(original.reload.attached_books).to be_empty
    end

    it "shows a hidden deleted tombstone and preserved comments only to original-context readers" do
      admin = User.create!(name: "Admin", email: "hidden-deleted-request-admin@example.com", password: "password123!", global_admin: true)
      stranger = User.create!(name: "Stranger", email: "hidden-deleted-request-stranger@example.com", password: "password123!")
      original_body = original.content
      original.comments.create!(user: viewer, content: "HIDDEN_DELETED_PRESERVED_COMMENT")
      Jjaeks::Hide.new(original, actor: admin, public_reason: "other").call!

      sign_in viewer
      get jjaek_path(original)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(original_body)

      sign_in original_author
      delete jjaek_path(original)
      expect(original.reload).to be_deleted
      expect(original).to be_hidden

      sign_in viewer
      get jjaek_path(original)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("jjaeks.labels.deleted"), "HIDDEN_DELETED_PRESERVED_COMMENT")
      expect(response.body).not_to include(original_body)

      sign_in stranger
      get jjaek_path(original)
      expect(response).to redirect_to(root_path)
      expect(response.body).not_to include(I18n.t("jjaeks.labels.deleted"))
      expect(response.body).not_to include("HIDDEN_DELETED_PRESERVED_COMMENT")
      expect(response.body).not_to include(original_body)
    end

    it "shows only the tombstone body and comments when a requote itself is deleted" do
      requote.comments.create!(user: original_author, content: "PRESERVED_REQUOTE_COMMENT")
      requote.destroy_or_tombstone!
      sign_in viewer

      get jjaek_path(requote)

      expect(response.body).to include(I18n.t("jjaeks.labels.deleted"), "PRESERVED_REQUOTE_COMMENT")
      expect(response.body).not_to include("REQUEST_VIEWER_REQUOTE_BODY")
      expect(response.body).not_to include("REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE")
    end

    it "rejects direct comment, like, and requote creation for a deleted jjaek" do
      original.comments.create!(user: viewer, content: "Keeps shell")
      original.destroy_or_tombstone!
      sign_in viewer

      expect {
        post jjaek_comments_path(original), params: { comment: { content: "Blocked" } }
      }.not_to change(Comment, :count)
      expect {
        post jjaek_like_path(original)
      }.not_to change(Like, :count)
      expect {
        post jjaeks_path, params: { jjaek: { content: "Blocked", quoted_jjaek_id: original.id } }
      }.not_to change(Jjaek, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    end

    it "does not show a requote entry for a private jjaek" do
      private_jjaek = viewer.jjaeks.create!(
        content: "REQUEST_PRIVATE_NO_REQUOTE_ENTRY",
        visibility: :private_jjaek
      )
      sign_in viewer

      get jjaek_path(private_jjaek)

      expect(response.body).not_to include(new_jjaek_path(quoted_jjaek_id: private_jjaek.id))
    end

    it "does not show a requote entry for a requote" do
      sign_in viewer

      get jjaek_path(requote)

      expect(response.body).not_to include(new_jjaek_path(quoted_jjaek_id: requote.id))
    end

    it "does not count the unsaved comment form object in the detail metadata" do
      original.comments.create!(user: viewer, content: "REQUEST_DETAIL_COMMENT")
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 1))
      expect(response.body).not_to include(I18n.t("jjaeks.meta.comments", count: 2))
    end

    it "shows the visible requote count on the original jjaek" do
      requote
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(response.body).to include(jjaek_requotes_path(original))
    end

    it "does not show a requote count when the jjaek has no visible requotes" do
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).not_to include(I18n.t("jjaeks.meta.requotes", count: 1))
    end

    it "does not include requotes the viewer cannot see in the count" do
      hidden_requoter = User.create!(name: "Hidden Requoter", email: "hidden-requoter@example.com", password: "password123!", password_confirmation: "password123!")
      BookFriendship.create!(requester: hidden_requoter, addressee: original_author, status: :accepted)
      hidden_requoter.jjaeks.create!(
        content: "HIDDEN_BOOK_FRIENDS_REQUOTE",
        quoted_jjaek: original,
        visibility: :book_friends
      )
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).not_to include(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(response.body).not_to include("HIDDEN_BOOK_FRIENDS_REQUOTE")
    end

    it "includes visible book-friends requotes in the count" do
      visible_requoter = User.create!(name: "Visible Requoter", email: "visible-requoter@example.com", password: "password123!", password_confirmation: "password123!")
      BookFriendship.create!(requester: visible_requoter, addressee: original_author, status: :accepted)
      BookFriendship.create!(requester: viewer, addressee: visible_requoter, status: :accepted)
      visible_requoter.jjaeks.create!(
        content: "VISIBLE_BOOK_FRIENDS_REQUOTE",
        quoted_jjaek: original,
        visibility: :book_friends
      )
      sign_in viewer

      get jjaek_path(original)

      expect(response.body).to include(I18n.t("jjaeks.meta.requotes", count: 1))
    end

    it "does not show a requote count on a requote" do
      sign_in viewer

      get jjaek_path(requote)

      expect(response.body).not_to include(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(response.body).not_to include(new_jjaek_path(quoted_jjaek_id: requote.id))
    end

    it "blocks a user's own requote when the original is no longer visible to them" do
      sign_in viewer
      requote
      friendship.destroy!

      get jjaek_path(requote)

      expect(response).to redirect_to(root_path)
    end

    it "blocks a user's own requote when the original becomes private" do
      sign_in viewer
      requote
      original.update!(visibility: :private_jjaek)

      get jjaek_path(requote)

      expect(response).to redirect_to(root_path)
    end

    it "shows the deletion notice to the requote author without exposing a legacy source name" do
      sign_in viewer
      requote
      original.destroy!
      requote.reload.update_columns(quoted_source_author_name: "LEGACY SOURCE AUTHOR")

      get jjaek_path(requote)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("REQUEST_VIEWER_REQUOTE_BODY")
      expect(response.body).to include(I18n.t("jjaeks.labels.deleted_quoted_source"))
      expect(response.body).not_to include("LEGACY SOURCE AUTHOR", "REQUEST_ORIGINAL_BOOK_FRIENDS_SOURCE")
      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{requote.id}")
      expect(card.at_css("a[href='#{user_path(original_author)}']")).to be_nil
    end
  end

  describe "GET /jjaeks/new" do
    it "uses the same stale response for hard-deleted and out-of-scope requote sources" do
      hard_deleted_source = original_author.jjaeks.create!(content: "HARD_DELETED_REQUOTE_FORM_SOURCE")
      hard_deleted_source_id = hard_deleted_source.id
      hard_deleted_source.destroy!
      out_of_scope_source = original
      friendship.destroy!
      sign_in viewer

      get new_jjaek_path, params: { quoted_jjaek_id: hard_deleted_source_id }
      hard_deleted_response = [ response.status, response.location, flash[:alert] ]

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.requote_source_unavailable"))

      get new_jjaek_path, params: { quoted_jjaek_id: out_of_scope_source.id }

      expect([ response.status, response.location, flash[:alert] ]).to eq(hard_deleted_response)
    end

    it "limits requote visibility options for a book-friends original" do
      sign_in viewer
      original

      get new_jjaek_path, params: { quoted_jjaek_id: original.id }

      expect(response).to have_http_status(:ok)
      choices = Nokogiri::HTML(response.body).css("#jjaek-publish-form input[type='radio'][name='jjaek[visibility]']")
      expect(choices.map { |choice| choice["value"] }).to eq(%w[book_friends private_jjaek])
      expect(choices.select { |choice| choice["checked"] }.map { |choice| choice["value"] }).to eq([ "book_friends" ])
      expect(choices.all? { |choice| choice.parent.name == "label" && choice.parent.at_css("svg") }).to be(true)
    end

    it "keeps public visibility available for a public original" do
      public_original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: original_author, content: "REQUEST_PUBLIC_REQUOTE_SOURCE", visibility: :public_jjaek)
      sign_in viewer

      get new_jjaek_path, params: { quoted_jjaek_id: public_original.id }

      expect(response).to have_http_status(:ok)
      choices = Nokogiri::HTML(response.body).css("#jjaek-publish-form input[type='radio'][name='jjaek[visibility]']")
      expect(choices.map { |choice| choice["value"] }).to eq(Jjaek.visibilities.keys)
      expect(choices.select { |choice| choice["checked"] }.map { |choice| choice["value"] }).to eq([ "public_jjaek" ])
      expect(choices.all? { |choice| choice.parent.name == "label" && choice.parent.at_css("svg") }).to be(true)
    end
  end

  describe "GET /" do
    it "shows a thumbnail card for a book-linked jjaek in the home feed" do
      illustrated_book = Book.create!(
        title: "THUMBNAIL_FEED_BOOK",
        authors_text: "Thumbnail Author",
        thumbnail: "https://example.com/thumbnail.jpg"
      )
      original_author.bookshelf_entries.create!(book: illustrated_book)
      original_author.active_follows.create!(followee: viewer)
      viewer.active_follows.create!(followee: original_author)
      create_jjaek_with_books(legacy_source_kind: "book", books: [ illustrated_book ], user: original_author, content: "REQUEST_BOOK_THUMBNAIL_FEED", visibility: :public_jjaek)
      sign_in viewer

      get root_path

      expect(response.body).to include("REQUEST_BOOK_THUMBNAIL_FEED")
      expect(response.body).to include("THUMBNAIL_FEED_BOOK")
      expect(response.body).to include("님의 짹")
      expect(response.body).to include("https://example.com/thumbnail.jpg")
    end

    it "shows jjaeks targeted at the viewer in the home feed" do
      original_author.jjaeks.create!(
        target_user: viewer,
        content: "REQUEST_TARGETED_AT_VIEWER_FEED",
        visibility: :book_friends
      )
      sign_in viewer

      get root_path

      expect(response.body).to include("REQUEST_TARGETED_AT_VIEWER_FEED")
      expect(response.body).to include(original_author.name)
      expect(response.body).to include(user_path(original_author))
      expect(response.body).to include(viewer.name)
      expect(response.body).to include(user_path(viewer))
      expect(response.body).to include("님에게 남긴 짹")
    end

    it "hides a requote from the home feed when the original is no longer visible to the viewer" do
      sign_in viewer
      requote
      friendship.destroy!

      get root_path

      expect(response.body).not_to include("REQUEST_VIEWER_REQUOTE_BODY")
    end

    it "does not show a deleted-source requote in another user's home feed" do
      public_original = original_author.jjaeks.create!(content: "REQUEST_PUBLIC_DELETED_SOURCE", visibility: :public_jjaek)
      public_requote = viewer.jjaeks.create!(content: "REQUEST_PUBLIC_REQUOTE_DELETED_SOURCE", quoted_jjaek: public_original, visibility: :public_jjaek)
      observer = User.create!(name: "Observer", email: "observer-deleted-source@example.com", password: "password123!", password_confirmation: "password123!")
      observer.active_follows.create!(followee: viewer)
      public_original.destroy!
      sign_in observer

      get root_path

      expect(response.body).not_to include(public_requote.content)
    end

    it "hides a requote from the home feed when the original becomes private" do
      sign_in viewer
      requote
      original.update!(visibility: :private_jjaek)

      get root_path

      expect(response.body).not_to include("REQUEST_VIEWER_REQUOTE_BODY")
    end

    it "shows a requote in the home feed when the original is still visible to the viewer" do
      sign_in viewer
      requote

      get root_path

      expect(response.body).to include("REQUEST_VIEWER_REQUOTE_BODY")
    end
  end
end
