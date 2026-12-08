require "rails_helper"

RSpec.describe "Books", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let!(:user) { User.create!(name: "Shelf Owner", email: "shelf-owner@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "서재에 있는 책", authors_text: "저자") }

  describe "GET /books/:id" do
    it "lists readable multi-book friend posts in each book timeline and rechecks friendship" do
      friend = User.create!(name: "Friend", email: "unified-preview@example.com", password: "password123!")
      friendship = BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      second_book = Book.create!(title: "Other preview book")
      sign_in friend
      posts = 4.times.map do |index|
        post jjaeks_path, params: { selected_books: [ book.id, second_book.id ], jjaek: { content: "Unified friend #{index}", visibility: :book_friends } }
        friend.jjaeks.find_by!(content: "Unified friend #{index}")
      end
      post jjaeks_path, params: { selected_books: [ book.id, second_book.id ], jjaek: { content: "Private unified friend", visibility: :private_jjaek } }
      sign_in user
      [ book, second_book ].each do |attached_book|
        get book_path(attached_book)
        page = Nokogiri::HTML(response.body)
        expect(page.css("#book-timeline #feed-items > article").map { |card| card["id"] }).to eq(posts.reverse.map { |record| "jjaek_#{record.id}" })
        activity = page.at_css("#book-friend-activities")
        expect(activity.css("article")).to be_empty
        expect(activity.text).to include(I18n.t("books.show.empty_friend_activities"))
      end
      friendship.destroy!
      get book_path(book)
      page = Nokogiri::HTML(response.body)
      expect(page.css("#book-timeline #feed-items > article, #book-friend-activities article")).to be_empty
    end

    it "combines original book jjaeks and recommendations without duplicates on each linked book" do
      other_book = Book.create!(title: "함께 추천하는 책")
      unrelated_book = Book.create!(title: "관련 없는 책")
      original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "Original book post")
      recommendation = build_jjaek_with_books(legacy_source_kind: "recommendation", user: user, content: "Two recommended books")
      recommendation.jjaek_book_attachments.build(book:, position: 0)
      recommendation.jjaek_book_attachments.build(book: other_book, position: 1)
      recommendation.save!
      unrelated = build_jjaek_with_books(legacy_source_kind: "recommendation", user: user, content: "Unrelated recommendation")
      unrelated.jjaek_book_attachments.build(book: unrelated_book, position: 0)
      unrelated.save!
      sign_in user

      get book_path(book)

      ids = Nokogiri::HTML(response.body).css("#feed-items > article").map { |card| card["id"] }
      expect(ids).to eq([ "jjaek_#{recommendation.id}", "jjaek_#{original.id}" ])
      expect(response.body).not_to include(unrelated.content)

      get book_path(other_book)

      ids = Nokogiri::HTML(response.body).css("#feed-items > article").map { |card| card["id"] }
      expect(ids).to eq([ "jjaek_#{recommendation.id}" ])
      expect(recommendation.reload.attributes).not_to have_key("book_id")
    end

    it "keeps private, nonfriend, and group recommendations out of the personal book list" do
      author = User.create!(name: "Recommender", email: "book-recommender@example.com", password: "password123!")
      group = Group.create!(name: "Private readers", group_admin: author, group_type: :private_group, lifecycle_status: :active)
      user.bookshelf_entries.create!(book:)
      contexts = [ { visibility: :public_jjaek }, { visibility: :private_jjaek },
                   { visibility: :book_friends }, { group: } ]
      recommendations = contexts.map.with_index do |attributes, index|
        recommendation = build_jjaek_with_books(legacy_source_kind: "recommendation", user: author, **attributes, content: "RECOMMENDATION_VISIBILITY_#{index}")
        recommendation.jjaek_book_attachments.build(book:, position: 0)
        recommendation.save!
        recommendation
      end
      sign_in user

      get book_path(book)

      ids = Nokogiri::HTML(response.body).css("#feed-items > article").map { |card| card["id"] }
      expect(ids).to eq([ "jjaek_#{recommendations.first.id}" ])
      recommendations.drop(1).each { |recommendation| expect(response.body).not_to include(recommendation.content) }
    end

    it "uses the existing group context and rechecks membership for group recommendations" do
      admin = User.create!(name: "Club admin", email: "book-recommendation-admin@example.com", password: "password123!")
      group = Group.create!(name: "Book club", group_admin: admin, group_type: :private_group, lifecycle_status: :active)
      membership = group.group_memberships.create!(user:, status: :active)
      user.bookshelf_entries.create!(book:)
      original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: admin, group:, content: "Group book post")
      recommendation = build_jjaek_with_books(legacy_source_kind: "recommendation", user: admin, group:, content: "Group recommendation")
      recommendation.jjaek_book_attachments.build(book:, position: 0)
      recommendation.save!
      personal = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "Personal book post")
      sign_in user

      get book_path(book, group_id: group.id)

      ids = Nokogiri::HTML(response.body).css("#feed-items > article").map { |card| card["id"] }
      expect(ids).to eq([ "jjaek_#{recommendation.id}", "jjaek_#{original.id}" ])
      expect(response.body).not_to include(personal.content)

      membership.destroy!
      get book_path(book, group_id: group.id)

      expect(response).not_to have_http_status(:ok)
      expect(response.body).not_to include(recommendation.content, original.content)
    end

    it "allows the shelf owner to open the book page" do
      entry = user.bookshelf_entries.create!(book:)
      entry.user_book.update!(status: :reading)
      stickers = 2.times.map do |index|
        StickerDefinition.create!(key: "book_detail_selected_#{index}", name: "선택 스티커 #{index}")
      end
      entry.user_book.sticker_definitions = stickers
      sign_in user

      get book_path(book, return_to: user_library_path(user))

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("서재에 있는 책")
      page = Nokogiri::HTML(response.body)
      tablist = page.at_css("[role='tablist']")
      tabs = tablist.css("[role='tab']")
      expect(tabs.map { |tab| tab.text.strip }).to eq(%w[reading jjaeks].map { |tab| I18n.t("books.show.tabs.#{tab}") })
      expect(tabs.map { |tab| tab["aria-selected"] }).to eq(%w[true false])
      expect(tabs.map { |tab| tab["tabindex"] }).to eq(%w[0 -1])
      expect(tablist.at_css("span[aria-hidden='true']").text).to eq("/")
      reading_actions = tablist.parent.at_css("[data-tab-panel='book-my-reading']:not([hidden])")
      expect(reading_actions.css("button[aria-haspopup='dialog']").map { |button| button.text.strip }).to eq([
        I18n.t("book_notes.new")
      ])
      expect(tablist.parent.at_css("[data-tab-panel='book-sharing'][hidden]")).to be_present
      reading = page.at_css("#book-my-reading:not([hidden])")
      expect(reading).to be_present
      activity = reading.at_css("section[aria-labelledby='book-reading-activity-title']")
      shelf = reading.at_css("section[aria-labelledby='book-reading-shelf-title']")
      expect(activity.next_element).to eq(shelf)
      expect(activity.at_css("#book-reading-activity-title").text).to eq(I18n.t("books.show.reading_record_title"))
      edit_activity = activity.at_css("button[aria-controls='book-reading-dialog']")
      expect(edit_activity.text.strip).to eq(I18n.t("books.show.edit_reading_record"))
      expect(edit_activity["aria-label"]).to eq(I18n.t("books.show.edit_reading_record_label"))
      expect(shelf.at_css("#book-reading-shelf-title").text).to eq(I18n.t("books.show.current_bookshelf"))
      shelf_link = shelf.at_css("a[href='#{user_library_path(user, bookshelf_id: entry.bookshelf_id)}']")
      expect(shelf_link.text).to eq(entry.bookshelf.name)
      expect(shelf_link["class"].split).to include(
        "border", "border-stone-200", "bg-stone-50", "font-semibold", "underline", "focus-visible:outline-2", "wrap-anywhere"
      )
      expect(shelf.at_css("button[aria-controls='book-move-dialog']").text.strip).to eq(I18n.t("books.show.manage_bookshelf"))
      expect(page.at_css("#book-sharing[hidden]")).to be_present
      state = page.at_css("#book-reading-dialog form[action='#{bookshelf_entry_path(entry)}']")
      expect(state).to be_present
      expect(state.at_css('[data-reading-status-card] legend').text).to eq(I18n.t("books.show.status_label"))
      expect(state.at_css('[data-reading-stickers-card] legend').text).to eq(I18n.t("bookshelf_entries.form.stickers"))
      expect(state.ancestors("dialog").first["id"]).to eq("book-reading-dialog")
      expect(state.ancestors("dialog").first["open"]).to be_nil
      expect(state.ancestors("[data-book-modal-auto-open-value='false']")).not_to be_empty
      header = page.at_css("h1").ancestors("section").first
      expect(state.ancestors("section").first).to eq(activity)
      expect(header.css("h2, dialog, [data-reading-status], [data-reading-sticker]")).to be_empty
      expect(activity.at_css("#book-reading-dialog h2").text).to eq(I18n.t("books.show.reading_record_title"))
      expect(activity.at_css("[data-reading-status='reading']")).to be_present
      expect(activity.css("[data-reading-sticker]").map { |badge| badge["data-reading-sticker"] }).to match_array(stickers.map(&:key))
      expect(reading.text).not_to include(I18n.t("books.show.library_context_title"))
      expect(response.body).to include('name="jjaek[content]"')
      expect(response.body).to include(I18n.t("jjaeks.actions.publish_short"))
    end

    it "renders the cover, bibliography, and external link without ISBN or description" do
      book.update!(title: "긴 제목 " * 12, authors_text: "긴 저자 이름 " * 8,
        translators_text: "긴 역자 이름 " * 8, published_on: Date.new(2026, 4, 22),
        publisher: "긴 출판사 이름 " * 8, isbn: "9780000000099",
        thumbnail: "https://example.com/detail-cover.jpg", description: "책 소개 " * 80,
        external_url: "https://example.com/detail")
      user.bookshelf_entries.create!(book:)
      sign_in user
      expect(BookSearches::KakaoAdapter).not_to receive(:search)

      get book_path(book)

      expect(response).to have_http_status(:ok)
      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(header.css("h1").map(&:text)).to eq([ book.title ])
      expect(header.css("img[alt='#{book.title}']").size).to eq(1)
      expect(header.css("dl dt").map(&:text)).to eq(%w[authors translators publisher published_on].map { |key| I18n.t("books.show.#{key}") })
      expect(header.css("dl dd").map(&:text)).to eq([ book.authors_text, book.translators_text, book.publisher, "2026. 4. 22." ])
      expect(header.text).not_to include(book.isbn, book.description)
      expect(header.css("#book-description, [data-controller='book-description']")).to be_empty
      expect(header.css("a[href='#{book.external_url}']").map { |link| link.text.strip }).to eq([ I18n.t("books.show.external_link") ])
    end

    it "omits the labels and rows for missing metadata" do
      book.update!(authors_text: " ", translators_text: nil, publisher: "제공된 출판사", published_on: nil, isbn: nil)
      sign_in user

      get book_path(book)

      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(header.css("dl dt").map(&:text)).to eq([ I18n.t("books.show.publisher") ])
      expect(header.css("dl dd").map(&:text)).to eq([ book.publisher ])
      book.update!(publisher: nil)
      get book_path(book)
      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(header.css("dl")).to be_empty
    end

    it "shows the current bookshelf context for a shelved book" do
      bookshelf = user.bookshelves.create!(name: "상세 책장", visibility: :private)
      user.bookshelf_entries.create!(book:, bookshelf:).user_book.update!(status: :reading)
      sign_in user

      get book_path(book)

      expect(response.body).to include(I18n.t("books.show.current_bookshelf"))
      expect(response.body).to include("상세 책장")
    end

    it "shows a bookshelf move form when the user has multiple bookshelves" do
      bookshelf = user.bookshelves.create!(name: "현재 상세 책장", visibility: :private, color_key: "red")
      target_bookshelf = user.bookshelves.create!(name: "옮길 상세 책장", visibility: :private, color_key: "blue")
      entry = user.bookshelf_entries.create!(book:, bookshelf:)
      group = Group.create!(name: "이동 문맥 동아리", group_admin: user, lifecycle_status: :active)
      sign_in user

      get book_path(book, group_id: group.id)

      expect(response.body).to include(%(action="#{move_bookshelf_entry_path(entry)}"))
      expect(response.body).to include(%(name="bookshelf_id"))
      expect(response.body).to include(%(value="book"))
      expect(response.body).to include(target_bookshelf.name)
      page = Nokogiri::HTML(response.body)
      dialog = page.at_css("#book-move-dialog")
      expect(dialog["open"]).to be_nil
      expect(dialog["aria-labelledby"]).to eq("book-move-dialog-title")
      form = dialog.at_css("form")
      expect(form.at_css("input[name='_method']")["value"]).to eq("patch")
      expect(form.at_css("input[name='expected_bookshelf_id']")["value"]).to eq(bookshelf.id.to_s)
      expect(form.at_css("input[name='return_to']")["value"]).to eq("book")
      expect(form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
      choices = form.css("input[type='radio'][name='bookshelf_id']")
      expect(choices.map { |choice| choice["value"] }).to match_array(user.bookshelves.ids.map(&:to_s))
      expect(choices.select { |choice| choice["checked"] }.map { |choice| choice["value"] }).to eq([ bookshelf.id.to_s ])
      current_badge = choices.find { |choice| choice["value"] == bookshelf.id.to_s }.parent
      target_badge = choices.find { |choice| choice["value"] == target_bookshelf.id.to_s }.parent
      expect(current_badge["class"].split).to eq(%w[ui-choice])
      expect(target_badge["class"]).to eq(current_badge["class"])
      expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("bookshelf_entries.actions.move"))

      remove_form = dialog.at_css(%(form[action="#{bookshelf_entry_path(entry)}"]))
      expect(remove_form.at_css("input[name='_method']")["value"]).to eq("delete")
      expect(remove_form["data-turbo-confirm"]).to include(
        I18n.t("bookshelf_entries.confirmations.remove"), I18n.t("bookshelf_entries.confirmations.reading_record_preserved")
      )
    end

    it "returns to the book and shows the add control after removing its only shelf placement" do
      entry = user.bookshelf_entries.create!(book:)
      group = Group.create!(name: "꺼내기 문맥 동아리", group_admin: user, lifecycle_status: :active)
      origin = root_path
      detail_path = book_path(book, group_id: group.id, return_to: origin)
      sign_in user
      get detail_path

      dialog = Nokogiri::HTML(response.body).at_css("#book-move-dialog")
      expect(dialog.at_css(%(form[action="#{move_bookshelf_entry_path(entry)}"]))).to be_nil
      expect(dialog.at_css(%(form[action="#{bookshelf_entry_path(entry)}"]))).to be_present

      delete bookshelf_entry_path(entry), params: { return_to: "book", group_id: group.id, book_return_to: origin }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(detail_path)
      follow_redirect!
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#book-shelf-dialog")).to be_present
      expect(page.at_css("#book-reading-dialog")).to be_nil
    end

    it "shows the book-context label for book-linked jjaeks" do
      book.update!(thumbnail: "https://example.com/book-context.jpg")
      user.bookshelf_entries.create!(book:).user_book.update!(status: :reading)
      book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "BOOK_CONTEXT_LABEL_BODY")
      sign_in user

      get book_path(book)

      expect(response.body).to include(book_jjaek.content)
      expect(response.body).to include(user.name)
      expect(response.body).to include(user_path(user))
      expect(response.body).to include(book.title)
      expect(response.body).to include("님의 짹")

      card = Nokogiri::HTML(response.body).at_css("#jjaek_#{book_jjaek.id}")
      panel_id = "comments_panel_book_#{book.id}_jjaek_#{book_jjaek.id}"
      link = card.at_css("#comment_action_jjaek_#{book_jjaek.id} a")
      expect(link.text.strip).to eq(I18n.t("jjaeks.meta.comments", count: 0))
      expect(link["href"]).to eq(jjaek_comments_path(book_jjaek, comments_context: :book, book_id: book.id))
      expect(link["data-turbo-stream"]).to eq("true")
      expect(link["aria-expanded"]).to eq("false")
      expect(link["aria-controls"]).to eq(panel_id)
      expect(card.at_css("##{panel_id}")).to be_present
      expect(card.text).to include(book.title, book.authors_text)
      expect(card.css("img[alt='#{book.title}']")).not_to be_empty

      get user_path(user)

      feed_card = Nokogiri::HTML(response.body).at_css("#jjaek_#{book_jjaek.id}")
      expect(feed_card.text).to include(book.title, book.authors_text, book_jjaek.content)
    end

    it "shows only original book jjaeks on the book page while keeping the requote count on the original" do
      user.bookshelf_entries.create!(book:).user_book.update!(status: :reading)
      original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "BOOK_ORIGINAL_BODY")
      requote = create_legacy_book_requote(user: user, book:, content: "BOOK_REQUOTE_BODY", quoted_jjaek: original)
      sign_in user

      get book_path(book)

      expect(response.body).to include(original.content)
      expect(response.body).to include(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(response.body).not_to include(requote.content)
    end

    it "keeps reading management separate while allowing an unshelved book attachment" do
      other_user = User.create!(name: "Other Reader", email: "other-book-reader@example.com", password: "password123!", password_confirmation: "password123!")
      create_jjaek_with_books(user: other_user, books: [ book ], content: "다른 독자의 공개 Jjaek")
      sign_in user

      get book_path(book)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("서재에 있는 책")
      expect(response.body).to include("다른 독자의 공개 Jjaek")
      page = Nokogiri::HTML(response.body)
      header = page.at_css("h1").ancestors("section").first
      expect(page.css("[role='tablist'], #book-my-reading, #book-reading-dialog, #book-note-editor")).to be_empty
      sharing = page.at_css("#book-sharing:not([hidden])")
      expect(sharing.at_css("button[aria-controls='book-shelf-dialog']").text.strip).to eq(I18n.t("bookshelf_entries.new.title"))
      expect(sharing.at_css("#book-shelf-dialog")).to be_present
      expect(sharing.at_css("button[aria-controls='book-jjaek-form']").text.strip).to eq(I18n.t("jjaeks.actions.publish_short"))
      expect(sharing.at_css("#book-jjaek-form[hidden]")).to be_present
      expect(sharing.at_css("#book-timeline #feed-items").text).to include("다른 독자의 공개 Jjaek")
      expect(sharing.at_css("#book-timeline + #book-friend-activities").text).to include(I18n.t("books.show.empty_friend_activities"))
      expect(header.text).not_to include(I18n.t("books.show.library_context_title"), I18n.t("books.show.read_only_description"))
      expect(response.body).to include(%(action="#{bookshelf_entries_path}"))
      expect(response.body).to include(%(name="book_id"))
      expect(response.body).to include(%(value="#{book.id}"))
      expect(response.body).not_to include("/bookshelf_entries/new")
      expect(response.body).to include(I18n.t("bookshelf_entries.new.title"))
      expect(response.body).not_to include('name="bookshelf_entry[status]"')
      expect(response.body).to include('name="jjaek[content]"')
    end

    it "shows the personal writing form inline with its visibility selector and a separate reading modal" do
      user.bookshelf_entries.create!(book: book)
      sign_in user

      get book_path(book)

      page = Nokogiri::HTML(response.body)
      form = page.at_css("form[action='#{jjaeks_path}']")
      expect(form).to be_present
      expect(form.ancestors("dialog")).to be_empty
      expect(page.at_css("[data-book-modal-auto-open-value='false']")).to be_present
      visibility_choices = form.css("input[type='radio'][name='jjaek[visibility]']")
      expect(visibility_choices.map { |choice| choice['value'] }).to eq(Jjaek.visibilities.keys)
      expect(visibility_choices.select { |choice| choice['checked'] }.map { |choice| choice['value'] }).to eq([ "public_jjaek" ])
      expect(visibility_choices.all? { |choice| choice.parent.name == "label" && choice.parent.at_css("svg") }).to be(true)
      expect(page.at_css("button[type='submit'][form='#{form['id']}']").text).to eq(I18n.t("jjaeks.actions.publish_short"))
      panel = page.at_css("#book-jjaek-form")
      expect(panel.at_css("#jjaek-composer")).to be_present
      expect(panel.at_css("textarea")["rows"]).to eq("4")
      expect(panel.at_css("[data-book-posting-target='title']")).to be_nil
      expect(page.at_css("form[action='#{bookshelf_entry_path(user.bookshelf_entries.find_by!(book:))}'] input[type='submit']")).to be_present
      header = page.at_css("h1").ancestors("section").first
      reading = page.at_css("#book-my-reading[hidden]")
      expect(reading.at_css("button[aria-controls='book-reading-dialog']").text.strip).to eq(I18n.t("books.show.edit_reading_record"))
      expect(reading.at_css("section[aria-labelledby='book-reading-activity-title']").text).to include(I18n.t("books.show.reading_record_empty"))
      expect(panel.ancestors("section")).not_to include(header)
      expect(page.at_css("#book-writing-dialog")).to be_nil
      expect(page.at_css("button[aria-controls='book-writing-dialog']")).to be_nil
      expect(page.at_css("#book-reading-dialog")).to be_present
      expect(reading.at_css("#book-notes")).to be_present
      expect(page.at_css("#book-sharing:not([hidden]) #book-jjaek-form[hidden]")).to eq(panel)
      sharing_actions = page.at_css("[role='tablist']").parent.at_css("[data-tab-panel='book-sharing']:not([hidden])")
      expect(sharing_actions.at_css("button[aria-controls='book-jjaek-form'][aria-expanded='false']").text.strip).to eq("짹")
    end

    it "ignores the retired quote input while preserving book reading and group context" do
      user.bookshelf_entries.create!(book:)
      author = User.create!(name: "Source author", email: "book-source-author@example.com", password: "password123!")
      original = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, content: "QUOTE_SOURCE")
      group = Group.create!(name: "Book club", group_admin: user, group_type: :public_group, lifecycle_status: :active)
      sign_in user

      get book_path(book, group_id: group.id, quote_id: original.id, return_to: root_path)

      page = Nokogiri::HTML(response.body)
      form = page.at_css("form[action='#{group_jjaeks_path(group)}']")
      expect(form).to be_present
      expect(form.ancestors("dialog")).to be_empty
      expect(form.ancestors("#book-jjaek-form")).not_to be_empty
      expect(form.at_css("input[name='jjaek[quoted_jjaek_id]']")).to be_nil
      expect(form.at_css("input[name='return_to']")["value"]).to eq(root_path)
      reading_form = page.at_css("#book-reading-dialog form[action='#{bookshelf_entry_path(user.bookshelf_entries.find_by!(book:))}']")
      expect(reading_form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
      expect(reading_form.at_css("input[name='quote_id']")).to be_nil
      expect(reading_form.at_css("input[name='return_to']")["value"]).to eq(root_path)

      patch bookshelf_entry_path(user.bookshelf_entries.find_by!(book:)), params: {
        group_id: group.id, quote_id: original.id, return_to: root_path,
        bookshelf_entry: { status: :reading, sticker_definition_ids: [] }
      }
      expect(response).to redirect_to(book_path(book, group_id: group.id, return_to: root_path))
    end

    it "shows errors in the inline writing form after a validation error" do
      user.bookshelf_entries.create!(book:)
      sign_in user

      post jjaeks_path, params: { selected_books: [ book.id ], book_context_id: book.id, return_to: user_library_path(user), jjaek: { content: "" } }

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#book-jjaeks-tab[aria-selected='true']")).to be_present
      expect(page.at_css("button[aria-controls='book-jjaek-form'][aria-expanded='true']")).to be_present
      form = page.at_css("#book-sharing:not([hidden]) #book-jjaek-form:not([hidden]) form[action='#{jjaeks_path}']")
      expect(form).to be_present
      expect(form.ancestors("dialog")).to be_empty
      expect(form.ancestors("#book-jjaek-form")).not_to be_empty
      expect(form.at_css("[role='alert']:not([hidden])")).to be_present
    end

    it "preserves the inline draft and length error after failed submission" do
      user.bookshelf_entries.create!(book:)
      sign_in user

      submitted_content = "x" * 201
      post jjaeks_path, params: { selected_books: [ book.id ], book_context_id: book.id, jjaek: { content: submitted_content } }

      expect(response).to have_http_status(:unprocessable_content)
      form = Nokogiri::HTML(response.body).at_css("form[action='#{jjaeks_path}']")
      expect(form.at_css("textarea[name='jjaek[content]']").text.strip).to eq(submitted_content)
      expect(form.text).to include(I18n.t("content_form.too_long", count: 200))
      expect(form.ancestors("dialog")).to be_empty
      expect(form.ancestors("#book-jjaek-form")).not_to be_empty
    end

    it "applies Jjaek visibility independently of shelf registration" do
      friend = User.create!(name: "Reader friend", email: "book-show-friend@example.com", password: "password123!")
      BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      public_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "UNSHELVED_PUBLIC_BOOK")
      friend_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "UNSHELVED_FRIEND_BOOK", visibility: :book_friends)
      private_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "UNSHELVED_PRIVATE_BOOK", visibility: :private_jjaek)
      sign_in user

      get book_path(book)

      expect(response.body).to include(public_jjaek.content)
      expect(response.body).to include(friend_jjaek.content, private_jjaek.content, 'name="jjaek[content]"')
      expect(response.body).not_to include('name="bookshelf_entry[status]"')

      user.bookshelf_entries.create!(book: book)
      get book_path(book)
      expect(response.body).to include(friend_jjaek.content, private_jjaek.content)
    end

    it "redirects guests before showing the library context" do
      user.bookshelf_entries.create!(book:).user_book.update!(status: :reading)

      get book_path(book)

      expect(response).to redirect_to(new_user_session_path)
    end

    it "offers single-choice bookshelf badges in a closed registration modal and saves the chosen shelf" do
      target_bookshelf = user.bookshelves.create!(name: "따로 담을 책장", visibility: :private)
      sign_in user

      get book_path(book)

      expect(response.body).to include(I18n.t("bookshelf_entries.form.target_bookshelf"))
      expect(response.body).to include(%(name="bookshelf_entry[bookshelf_id]"))
      expect(response.body).to include("따로 담을 책장")

      page = Nokogiri::HTML(response.body)
      dialog = page.at_css("#book-shelf-dialog")
      expect(dialog["open"]).to be_nil
      expect(dialog["aria-labelledby"]).to eq("book-shelf-dialog-title")
      choices = dialog.css("input[type='radio'][name='bookshelf_entry[bookshelf_id]']")
      expect(choices.map { |choice| choice["value"] }).to match_array(user.bookshelves.ids.map(&:to_s))
      expect(choices.select { |choice| choice["checked"] }.map { |choice| choice["value"] }).to eq([ user.bookshelves.default_first.first.id.to_s ])
      expect(page.at_css("#book-writing-dialog")).to be_nil
      expect(page.at_css("input[name='bookshelf_entry[status]']")).to be_nil

      post bookshelf_entries_path, params: { book_id: book.id, bookshelf_entry: { bookshelf_id: target_bookshelf.id } }

      expect(response).to redirect_to(book_path(book))
      expect(user.bookshelf_entries.find_by!(book:).bookshelf).to eq(target_bookshelf)
    end

    it "adds a read-only book to the shelf and returns to the writable book page" do
      sign_in user

      expect {
        post bookshelf_entries_path, params: {
          book_id: book.id
        }
      }.to change(user.bookshelf_entries, :count).by(1)

      expect(response).to redirect_to(book_path(book))
      expect(user.user_books.find_by!(book:).status).to be_nil

      follow_redirect!

      expect(response.body).to include(%(action="#{bookshelf_entry_path(user.bookshelf_entries.find_by!(book:))}"))
      expect(response.body).to include('name="jjaek[content]"')

      document = Nokogiri::HTML(response.body)
      status_select = document.at_css('select[name="bookshelf_entry[status]"]')
      status_choices = document.css('input[type="radio"][name="bookshelf_entry[status]"]')

      expect(status_select).to be_nil
      expect(status_choices.map { |choice| choice["value"] }).to match_array([ "", *UserBook.statuses.keys ])
      expect(status_choices.select { |choice| choice.attribute("checked") }.map { |choice| choice["value"] }).to eq([ "" ])
    end

    it "shows only accepted friends' visible activity and readable personal book jjaeks" do
      book.update!(title: "그리스 로마 신화 31: <em>새로운 여정</em> & 끝!")
      friend = User.create!(name: "Book friend", email: "book-preview-friend@example.com", password: "password123!")
      private_friend = User.create!(name: "Private friend", email: "book-preview-private@example.com", password: "password123!")
      stranger = User.create!(name: "Stranger", email: "book-preview-stranger@example.com", password: "password123!")
      BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      BookFriendship.create!(requester: user, addressee: private_friend, status: :accepted)
      public_shelf = friend.bookshelves.create!(name: "Open shelf", visibility: :public)
      private_shelf = private_friend.bookshelves.create!(name: "Secret shelf", visibility: :private)
      public_entry = friend.bookshelf_entries.create!(book:, bookshelf: public_shelf)
      private_entry = private_friend.bookshelf_entries.create!(book:, bookshelf: private_shelf)
      visible_activity = public_entry.book_activities.create!(user: friend, book:, action: :added_to_shelf)
      private_activity = private_entry.book_activities.create!(user: private_friend, book:, action: :status_changed)
      own_entry = user.bookshelf_entries.create!(book:)
      own_activity = own_entry.book_activities.create!(user:, book:, action: :added_to_shelf)
      stranger_entry = stranger.bookshelf_entries.create!(book:)
      stranger_activity = stranger_entry.book_activities.create!(user: stranger, book:, action: :added_to_shelf)
      own_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user:, content: "OWN_BOOK_POST", visibility: :private_jjaek)
      stranger_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: stranger, content: "STRANGER_PUBLIC_PREVIEW")
      public_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "FRIEND_PUBLIC_PREVIEW")
      private_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "FRIEND_PRIVATE_PREVIEW", visibility: :private_jjaek)
      hidden_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "FRIEND_HIDDEN_PREVIEW")
      hidden_jjaek.update_column(:hidden_at, Time.current)
      deleted_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "FRIEND_DELETED_PREVIEW")
      deleted_jjaek.update_columns(content: "", deleted_at: Time.current)
      sign_in user

      get book_path(book, tab: "jjaeks", return_to: user_library_path(user))

      page = Nokogiri::HTML(response.body)
      section = page.at_css("#book-sharing:not([hidden]) > #book-timeline + #book-friend-activities")
      expect(section.at_css("h2").text).to eq("책친구의 독서 활동")
      expect(section.text).not_to include(I18n.t("books.show.empty_friend_activities"))
      expect(section.css("article").map { |card| card["id"] }).to eq([ "book_friend_activity_book_activity_#{visible_activity.id}" ])
      [ private_activity, own_activity, stranger_activity ].each do |activity|
        expect(page.at_css("#book_friend_activity_book_activity_#{activity.id}")).to be_nil
      end
      activity_card = section.at_css("#book_friend_activity_book_activity_#{visible_activity.id}")
      message = activity_card.at_css("p.leading-6")
      expect(message.text).to eq("Book friend님이 #{book.title}을 서재에 담았습니다.")
      expect(message.css("strong").map(&:text)).to eq([ book.title ])
      expect(message.at_css("strong").element_children).to be_empty
      expect(activity_card.css("[data-reading-status], [data-reading-sticker]")).to be_empty
      expect(activity_card.css("a[href='#{user_path(friend)}']").size).to eq(2)
      expect(activity_card.at_css("img[alt='#{friend.name}']")).to be_present
      timeline = page.at_css("#book-timeline")
      [ own_jjaek, public_jjaek, stranger_jjaek ].each do |jjaek|
        expect(timeline.at_css("#jjaek_#{jjaek.id}").text).to include(jjaek.content)
        expect(section.text).not_to include(jjaek.content)
      end
      expect(timeline.css("#jjaek_#{private_jjaek.id}, #jjaek_#{hidden_jjaek.id}")).to be_empty
      expect(timeline.at_css("#jjaek_#{deleted_jjaek.id}").text).to include(I18n.t("jjaeks.labels.deleted"))
      friend_card = timeline.at_css("#jjaek_#{public_jjaek.id}")
      expect(friend_card.text).to include("Book friend님의 짹", book.title, book.authors_text)
      expect(friend_card.at_css("img[alt='#{friend.name}']")).to be_present
      expect(friend_card.at_css("a[href^='#{book_path(book)}']")).to be_present
      expect(page.css("#jjaek_#{public_jjaek.id}").size).to eq(1)
    end

    it "keeps likes, comments, and requotes working on the single timeline card for a friend" do
      friend = User.create!(name: "Card friend", email: "book-preview-actions@example.com", password: "password123!")
      BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      user.bookshelf_entries.create!(book:)
      jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "FRIEND_CARD_ACTIONS")
      create_legacy_book_requote(user: user, book:, quoted_jjaek: jjaek, content: "MY_REQUOTE_FOR_FRIEND_CARD")
      sign_in user

      get book_path(book)

      page = Nokogiri::HTML(response.body)
      book_list = page.at_css("#book-timeline #jjaek_#{jjaek.id}")
      expect(book_list).to be_present
      expect(page.at_css("#book-friend-activities").text).not_to include(jjaek.content)
      expect(book_list.text).to include("Card friend님의 짹", jjaek.content)
      expect(book_list.at_css("a[href='#{jjaek_requotes_path(jjaek, return_to: book_path(book))}']").text.strip).to eq(I18n.t("jjaeks.meta.requotes", count: 1))
      expect(book_list.css("a").map { |link| link.text.strip }).to include(I18n.t("jjaeks.actions.view"))
      ids = [ book_list["id"], *book_list.css("[id]").map { |node| node["id"] } ]
      expect(ids.uniq.size).to eq(ids.size)
      expect(book_list.at_css("#like_action_jjaek_#{jjaek.id}")).to be_present
      expect(book_list.at_css("#comment_action_jjaek_#{jjaek.id}")).to be_present
      expect(book_list.at_css("#comments_panel_book_#{book.id}_jjaek_#{jjaek.id}")).to be_present

      post jjaek_like_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response.body).to include(%(target="like_action_jjaek_#{jjaek.id}"), %(target="book_friend_like_action_jjaek_#{jjaek.id}"))
      expect(response.body).to include(I18n.t("jjaeks.meta.likes", count: 1))

      post jjaek_comments_path(jjaek),
           params: { comment: { content: "FRIEND_POST_COMMENT" }, comments_context: "book", book_id: book.id },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
      comments_panel = "comments_panel_book_#{book.id}_jjaek_#{jjaek.id}"
      expect(response.body).to include(%(target="#{comments_panel}"))
      toggle = Nokogiri::HTML(response.body).at_css("#comment_action_jjaek_#{jjaek.id} a")
      expect(toggle["aria-expanded"]).to eq("true")
      expect(toggle["href"]).to eq(jjaek_comments_path(jjaek, comments_context: :book, book_id: book.id, panel_state: :closed))
      expect(response.body).not_to include(%(target="book_friend_comment_action_jjaek_#{jjaek.id}"))
      expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 1))
      comment = jjaek.comments.find_by!(content: "FRIEND_POST_COMMENT")
      panel = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='#{comments_panel}'] template")
      expect(panel.at_css("#comment_#{comment.id}").text).to include(comment.content)
      expect(panel.at_css("textarea[name='comment[content]'][id^='#{comments_panel}_new_comment_']")).to be_present

      get jjaek_comments_path(jjaek, comments_context: "book", book_id: book.id),
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response.body).to include(%(id="comment_#{comment.id}"))
      expect(response.body).not_to include(%(id="book_friend_comment_#{comment.id}"))

      delete jjaek_like_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response.body).to include(%(target="like_action_jjaek_#{jjaek.id}"), %(target="book_friend_like_action_jjaek_#{jjaek.id}"))

      delete jjaek_comment_path(jjaek, comment),
             params: { comments_context: "book", book_id: book.id },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response.body).to include(%(target="comments_panel_book_#{book.id}_jjaek_#{jjaek.id}"))
      expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
      expect(response.body).not_to include(%(target="book_friend_comment_action_jjaek_#{jjaek.id}"))
    end

    it "shows recorded status and sticker changes instead of the current bookshelf entry" do
      friend = User.create!(name: "History friend", email: "book-preview-history@example.com", password: "password123!")
      BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      shelf = friend.bookshelves.create!(name: "Open shelf", visibility: :public)
      entry = friend.bookshelf_entries.create!(book:, bookshelf: shelf)
      entry.user_book.update!(status: :wish)
      added = StickerDefinition.create!(key: "loved_it", name: "좋았어요")
      removed = StickerDefinition.create!(key: "recommended_to_me", name: "추천받았어요")
      current = StickerDefinition.create!(key: "stayed_with_me", name: "마음에 남아요")
      entry.user_book.sticker_definitions << current
      activity = entry.book_activities.create!(user: friend, book:, action: :bookshelf_entry_updated, metadata: {
        from_status: "reading", to_status: "finished",
        added_sticker_definition_ids: [ added.id ], added_sticker_names: [ added.name ],
        removed_sticker_definition_ids: [ removed.id ], removed_sticker_names: [ removed.name ]
      })
      legacy_activity = entry.book_activities.create!(user: friend, book:, action: :sticker_removed, metadata: { sticker_name: "옛 스티커" })
      sign_in user

      get book_path(book)

      page = Nokogiri::HTML(response.body)
      card = page.at_css("#book_friend_activity_book_activity_#{activity.id}")
      expect(card.css("[data-reading-status]").map { |badge| badge["data-reading-status"] }).to eq([ "finished" ])
      expect(card.css("[data-reading-sticker]").map { |badge| badge["data-reading-sticker"] }).to eq([ "loved_it", "recommended_to_me" ])
      expect(card.at_css("p.leading-6").css("[data-reading-status], [data-reading-sticker]").size).to eq(3)
      expect(card.text).to include("붙였고", "제거했습니다")
      expect(card.text).not_to include(current.name)
      expect(page.at_css("#book_friend_activity_book_activity_#{legacy_activity.id}").text).to include("옛 스티커")
    end

    it "rechecks the friendship and current bookshelf visibility for old activity" do
      friend = User.create!(name: "Visibility friend", email: "book-preview-visibility@example.com", password: "password123!")
      friendship = BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      shelf = friend.bookshelves.create!(name: "Changing shelf", visibility: :book_friends)
      entry = friend.bookshelf_entries.create!(book:, bookshelf: shelf)
      activity = entry.book_activities.create!(user: friend, book:, action: :bookshelf_entry_updated, metadata: { from_status: nil, to_status: "reading" })
      sign_in user

      get book_path(book)
      section = Nokogiri::HTML(response.body).at_css("#book-sharing:not([hidden]) > #book-timeline + #book-friend-activities")
      expect(section.at_css("#book_friend_activity_book_activity_#{activity.id}")).to be_present

      shelf.update!(visibility: :private)
      get book_path(book)
      expect(response.body).not_to include(%(id="book_friend_activity_book_activity_#{activity.id}"))
      section = Nokogiri::HTML(response.body).at_css("#book-sharing > #book-friend-activities")
      expect(section.text).to include(I18n.t("books.show.empty_friend_activities"))

      shelf.update!(visibility: :public)
      friendship.destroy!
      get book_path(book)
      expect(response.body).not_to include(%(id="book_friend_activity_book_activity_#{activity.id}"))
    end

    it "limits friend reading activity to the latest three BookActivity records with stable ties" do
      friend = User.create!(name: "Timeline friend", email: "book-preview-order@example.com", password: "password123!")
      BookFriendship.create!(requester: user, addressee: friend, status: :accepted)
      entry = friend.bookshelf_entries.create!(book:)
      time = Time.zone.parse("2026-10-19 12:00:00")
      activities = Array.new(4) do |index|
        entry.book_activities.create!(user: friend, book:, action: :added_to_shelf, created_at: index < 2 ? time : time - 1.second)
      end
      jjaeks = Array.new(4) do |index|
        create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: friend, content: "PREVIEW_ORDER_#{index}", created_at: time)
      end
      sign_in user

      get book_path(book)

      page = Nokogiri::HTML(response.body)
      ids = page.css("#book-friend-activities article").map { |card| card["id"] }
      expect(ids).to eq(activities.values_at(1, 0, 3).map { |activity| "book_friend_activity_book_activity_#{activity.id}" })
      expect(page.css("#book-timeline #feed-items > article").map { |card| card["id"] }).to eq(jjaeks.reverse.map { |jjaek| "jjaek_#{jjaek.id}" })
    end
  end

  describe "GET /books/lookup" do
    it "previews a new search result without writing and adds it to the shelf on POST" do
      sign_in user
      expect(BookSearches::KakaoAdapter).to receive(:search).with(query: "검색한 책", page: 1, size: 10).once.and_return(
        "documents" => [ {
          "title" => "검색한 책", "authors" => [ "검색 저자" ], "publisher" => "검색 출판사",
          "translators" => [ "첫 역자", "둘째 역자" ], "datetime" => "2026-04-22T00:15:00.000+09:00",
          "thumbnail" => "https://example.com/cover.jpg", "isbn" => "9780000000001",
          "contents" => "검색 설명", "url" => "https://example.com/books/1"
        } ], "meta" => { "is_end" => true }
      )
      get book_search_path, params: { query: "검색한 책" }
      token = Nokogiri::HTML(response.body).at_css("input[name='search_result_token']")["value"]

      expect {
        get lookup_books_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("검색한 책", "검색 저자", "검색 설명", "https://example.com/cover.jpg")
      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(header.css("dl dd").map(&:text)).to eq([ "검색 저자", "첫 역자, 둘째 역자", "검색 출판사", "2026. 4. 22.", "9780000000001" ])
      expect(response.body).to include('name="search_result_token"', I18n.t("bookshelf_entries.new.title"))
      expect(response.body).not_to include('name="book_id"')
      registration = Nokogiri::HTML(response.body).at_css("#book-shelf-dialog form")
      expect(registration.at_css("input[name='search_result_token']")["value"]).to eq(token)

      expect {
        post bookshelf_entries_path, params: { search_result_token: token }
      }.to change(Book, :count).by(1).and change(BookshelfEntry, :count).by(1)

      stored_book = Book.find_by!(isbn: "9780000000001")
      expect(response).to redirect_to(book_path(stored_book))
      expect(stored_book.published_on).to eq(Date.new(2026, 4, 22))
      expect(stored_book.translators_text).to eq("첫 역자, 둘째 역자")
      follow_redirect!
      expect(response.body).to include("첫 역자, 둘째 역자", "2026. 4. 22.")
    end

    it "redirects to an existing book without changing its metadata" do
      existing_book = Book.create!(
        title: "기존 책",
        authors_text: "기존 저자",
        translators_text: "기존 역자", published_on: Date.new(2000, 1, 2),
        isbn: "9780000000002",
        external_url: "https://example.com/books/2"
      )
      sign_in user
      token = search_result_token_for({
        title: "기존 책 새 제목", authors_text: "검색 저자", publisher: "검색 출판사",
        translators_text: "새 역자", published_on: Date.new(2026, 4, 22),
        thumbnail: nil, isbn: "9780000000002", contents_excerpt: "검색 설명",
        url: "https://example.com/books/2"
      })
      original_attributes = existing_book.attributes

      expect {
        get lookup_books_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }

      expect(response).to redirect_to(book_path(existing_book))
      expect(existing_book.reload.attributes).to eq(original_attributes)
      expect {
        post bookshelf_entries_path, params: { search_result_token: token }
      }.to change(BookshelfEntry, :count).by(1)
      expect(existing_book.reload.attributes).to eq(original_attributes)
    end

    it "does not write when search ISBN and URL identify different books" do
      Book.create!(title: "ISBN 책", isbn: "9780000000002")
      Book.create!(title: "URL 책", external_url: "https://example.com/collision")
      sign_in user
      token = search_result_token_for({
        title: "충돌 책", authors_text: "저자", publisher: "", thumbnail: nil,
        isbn: "9780000000002", contents_excerpt: "", url: "https://example.com/collision"
      })

      expect {
        get lookup_books_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }

      expect(response).to redirect_to(book_search_path)
      expect(flash[:alert]).to eq(I18n.t("book_search.errors.identity_conflict"))
    end

    it "previews a book with unsafe URLs using the default cover without writing" do
      sign_in user
      token = BookSearches::ResultToken.issue({
        title: "표지 없는 책", authors_text: "저자", publisher: "", thumbnail: "javascript:alert(1)",
        isbn: "9780000000002", contents_excerpt: "소개", url: "file:///etc/passwd"
      }, user: user)

      expect {
        get lookup_books_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("표지 없는 책", "저자", "소개", I18n.t("books.thumbnail.no_thumbnail"))
      expect(response.body).not_to include("javascript:alert(1)", "file:///etc/passwd")
    end

    it "rejects a tampered or expired search result without writing" do
      sign_in user
      token = search_result_token_for({
        title: "만료 책", authors_text: "저자", publisher: "출판사", thumbnail: nil,
        isbn: "9780000000003", contents_excerpt: "소개", url: "https://example.com/books/3"
      })

      expect {
        get lookup_books_path, params: { search_result_token: "#{token}tampered" }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }
      expect(response).to redirect_to(book_search_path)
      expect(flash[:alert]).to eq(I18n.t("book_search.errors.invalid_result"))

      travel_to(31.minutes.from_now) do
        expect {
          get lookup_books_path, params: { search_result_token: token }
        }.not_to change { [ Book.count, BookshelfEntry.count ] }
        expect(response).to redirect_to(book_search_path)
        expect(flash[:alert]).to eq(I18n.t("book_search.errors.invalid_result"))
      end
    end

    it "keeps the group context through search preview and shelf creation" do
      group_admin = User.create!(name: "Admin", email: "book-lookup-group-admin@example.com", password: "password123!")
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Readers", group_type: :private_group)
      group.group_memberships.create!(user:, status: :active)
      sign_in user
      token = search_result_token_for(
        {
          title: "동아리 검색 책", authors_text: "저자", publisher: "출판사", thumbnail: nil,
          isbn: "9780000000004", contents_excerpt: "소개", url: "https://example.com/books/4"
        }, group_id: group.id
      )

      get lookup_books_path, params: { search_result_token: token, group_id: group.id }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('name="group_id"', "동아리 검색 책")

      post bookshelf_entries_path, params: { search_result_token: token, group_id: group.id }

      expect(response).to redirect_to(book_path(Book.find_by!(isbn: "9780000000004"), group_id: group.id))
    end
  end

  def search_result_token_for(result, group_id: nil)
    allow(BookSearches::SearchService).to receive(:call).with(query: result[:title], page: 1).and_return(
      results: [ result ], meta: { total_count: 1, pageable_count: 1, is_end: true }
    )
    get book_search_path, params: { query: result[:title], group_id: }

    Nokogiri::HTML(response.body).at_css('input[name="search_result_token"]')["value"]
  end
end
