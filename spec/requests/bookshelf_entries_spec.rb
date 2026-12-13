require "rails_helper"

RSpec.describe "BookshelfEntries", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let!(:user) { User.create!(name: "Reader", email: "reader-shelf@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book_friend) { User.create!(name: "Friend", email: "friend-shelf@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:stranger) { User.create!(name: "Stranger", email: "stranger-shelf@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:sticker) { StickerDefinition.create!(key: "bookshelf_entries_spec_loved_it", name: "좋았어요") }

  let!(:user_book) { Book.create!(title: "내 서재 책", authors_text: "저자") }
  let!(:friend_book) { Book.create!(title: "친구 서재 책", authors_text: "저자") }
  let!(:stranger_book) { Book.create!(title: "낯선 사람 서재 책", authors_text: "저자") }

  before do
    user.bookshelf_entries.create!(book: user_book).user_book.update!(status: :reading)
    book_friend.bookshelf_entries.create!(book: friend_book).user_book.update!(status: :wish)
    stranger.bookshelf_entries.create!(book: stranger_book).user_book.update!(status: :finished)
    BookFriendship.create!(requester: user, addressee: book_friend, status: :accepted)
  end

  it "adds a searched book to the shelf without a status" do
    sign_in user
    token = search_result_token_for(title: "서재의 책", authors_text: "저자", publisher: "출판사", isbn: "1234", url: "https://example.com/shelf-book")

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.to change(Book, :count).by(1).and change(BookshelfEntry, :count).by(1)

    expect(response).to redirect_to(book_path(Book.last))
    expect(BookshelfEntry.last.user_book.status).to be_nil
    expect(BookshelfEntry.last.user_book.sticker_definitions).to be_empty
    expect(BookshelfEntry.last.bookshelf).to eq(user.default_bookshelf)
  end

  it "updates the search result card when adding a searched book with Turbo" do
    sign_in user
    token = search_result_token_for(
      title: "터보 검색 책", authors_text: "저자", publisher: "출판사",
      isbn: "turbo-search-001", contents_excerpt: "소개", url: "https://example.com/turbo-search-001"
    )

    expect {
      post bookshelf_entries_path,
           params: {
             bookshelf_entry_source: "book_search",
             search_result_token: token
           },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookshelfEntry, :count).by(1)

    target = "book_search_result_#{Digest::SHA256.hexdigest("turbo-search-001")[0, 12]}"
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="#{target}"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("book_search.actions.in_shelf"))
    expect(response.body).not_to include(I18n.t("book_search.actions.add_to_shelf"))
    card = Nokogiri::HTML(response.body).at_css("turbo-stream[action='replace'] template article")
    expect(card.at_css("button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_shelf"))
    flash_template = Nokogiri::HTML(response.body).at_css("turbo-stream[action='update'][target='flash-messages'] template")
    expect(flash_template.css("[role='status']").size).to eq(1)
    notice = flash_template.at_css("[role='status']")
    expect(notice.text.strip).to eq(I18n.t("bookshelf_entries.notices.created"))
    expect(notice["class"].split).to include("border-green-200", "bg-green-50", "text-green-800")
    expect(flash_template.css("#flash-messages, [role='alert'], [aria-live]")).to be_empty
  end

  [ :stored, :external ].each do |source|
    it "replaces only the #{source} card with its actual bookshelf and preserves it on duplicate registration" do
      shelf = user.bookshelves.create!(name: "선택한 실제 책장", visibility: :private)
      group = Group.create!(name: "Shelf club", group_admin: user, group_type: :private_group, lifecycle_status: :active)
      return_path = book_search_path(query: "Selection", page: 2, group_id: group.id, search_origin: group_path(group))
      attributes = { title: "Selection book", isbn: "selection-turbo", url: "https://example.com/selection-turbo" }
      if source == :stored
        book = Book.create!(title: attributes[:title])
        source_params = { book_id: book.id }
        target = "book_search_result_stored_#{book.id}"
      else
        source_params = { search_result_token: BookSearches::ResultToken.issue(attributes, user: user) }
        target = "book_search_result_#{Digest::SHA256.hexdigest(attributes[:isbn])[0, 12]}"
      end
      params = source_params.merge(bookshelf_entry_source: "book_search", group_id: group.id, return_to: return_path,
                                   bookshelf_entry: { bookshelf_id: shelf.id })
      sign_in user

      expect {
        post bookshelf_entries_path, params: params, headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change(BookshelfEntry, :count).by(1).and change(BookActivity, :count).by(1)

      entry = user.bookshelf_entries.order(:id).last
      expect(entry.bookshelf).to eq(shelf)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      page = Nokogiri::HTML(response.body)
      replacements = page.css("turbo-stream[action='replace']")
      expect(replacements.size).to eq(1)
      expect(replacements.first["target"]).to eq(target)
      card = replacements.first.at_css("template article")
      expect(card["id"]).to eq(target)
      expect(card.at_css("button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name))
      expect(card.at_css("a")["href"]).to eq(book_path(entry.book, group_id: group.id, return_to: return_path))
      expect(card.css("form, dialog")).to be_empty
      expect(page.at_css("turbo-stream[action='update'][target='flash-messages']")).to be_present

      params[:bookshelf_entry] = { bookshelf_id: user.default_bookshelf.id }
      expect {
        post bookshelf_entries_path, params: params, headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count ] }
      expect(entry.reload.bookshelf).to eq(shelf)
      card = Nokogiri::HTML(response.body).at_css("turbo-stream[action='replace'] template article")
      expect(card.at_css("button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name))
    end
  end

  it "adds a searched book to the selected owned bookshelf" do
    target_bookshelf = user.bookshelves.create!(name: "선택한 책장", visibility: :private)
    sign_in user
    token = search_result_token_for(title: "선택 책장 책", authors_text: "저자", isbn: "selected-shelf-001", url: "https://example.com/selected-shelf-001")

    post bookshelf_entries_path, params: {
      search_result_token: token,
      bookshelf_entry: {
        bookshelf_id: target_bookshelf.id
      }
    }

    expect(response).to redirect_to(book_path(Book.last))
    expect(BookshelfEntry.last.bookshelf).to eq(target_bookshelf)
  end

  it "ignores edited hidden book fields and reuses a verified search result" do
    sign_in user
    token = search_result_token_for(title: "검증된 책", authors_text: "실제 저자", isbn: "verified-001", url: "https://example.com/verified-001")

    expect {
      post bookshelf_entries_path, params: {
        search_result_token: token,
        book: { title: "조작한 제목", authors_text: "조작한 저자", isbn: "forged-001" }
      }
    }.to change(Book, :count).by(1).and change(BookshelfEntry, :count).by(1)

    created_book = Book.find_by!(isbn: "verified-001")
    expect(created_book.title).to eq("검증된 책")
    expect(created_book.authors_text).to eq("실제 저자")
    expect(Book.exists?(isbn: "forged-001")).to be(false)

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }
    expect(response).to redirect_to(book_path(created_book))
  end

  it "reuses the same Book for ISBN-10 and ISBN-13 search results" do
    sign_in user
    first_token = search_result_token_for(title: "ISBN-10 검색", authors_text: "저자", isbn: "8996991341")
    second_token = search_result_token_for(title: "ISBN-13 검색", authors_text: "다른 저자", isbn: "9788996991342")
    post bookshelf_entries_path, params: { search_result_token: first_token }
    book = Book.find_by!(canonical_isbn: "9788996991342")

    expect {
      post bookshelf_entries_path, params: { search_result_token: second_token }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }

    expect(response).to redirect_to(book_path(book))
    expect(book.reload.isbn).to eq("8996991341")
    expect(book.title).to eq("ISBN-10 검색")
  end

  it "rejects an unidentifiable search result without writing" do
    sign_in user
    token = search_result_token_for(title: "식별자 없는 책", authors_text: "저자", isbn: "1111")

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.not_to change { [ Book.count, UserBook.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("book_search.errors.missing_identity"))
  end

  it "rejects ISBN and URL identifiers that point to different Books" do
    Book.create!(title: "ISBN 책", isbn: "9780000000002")
    Book.create!(title: "URL 책", external_url: "https://example.com/collision")
    sign_in user
    token = search_result_token_for(
      title: "충돌 책", authors_text: "저자", isbn: "9780000000002", url: "https://example.com/collision"
    )

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("book_search.errors.identity_conflict"))
  end

  it "rejects a composite result containing different valid ISBN-13 values" do
    sign_in user
    token = search_result_token_for(
      title: "모호한 책", authors_text: "저자", isbn: "9780000000002 9780000000019"
    )

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count ] }

    expect(flash[:alert]).to eq(I18n.t("book_search.errors.identity_conflict"))
  end

  it "retries a competing first registration after finding the same Book outside the failed transaction" do
    sign_in user
    token = search_result_token_for(title: "동시 등록 책", authors_text: "저자", isbn: "9780000000002")
    first_attempt = true
    allow(Book).to receive(:transaction).and_wrap_original do |original, *args, &block|
      if first_attempt
        first_attempt = false
        Book.insert_all!([ {
          title: "동시 등록 책", isbn: "9780000000002", canonical_isbn: "9780000000002"
        } ])
        raise ActiveRecord::RecordNotUnique, "index_books_on_canonical_isbn_unique"
      end

      original.call(*args, &block)
    end

    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.to change(Book, :count).by(1).and change(BookshelfEntry, :count).by(1)

    expect(response).to redirect_to(book_path(Book.find_by!(canonical_isbn: "9780000000002")))
  end

  it "does not change an existing Book's metadata when adding it by book_id" do
    existing_book = Book.create!(title: "원래 제목", authors_text: "원래 저자", isbn: "existing-001")
    original_attributes = existing_book.attributes
    sign_in user

    expect {
      post bookshelf_entries_path, params: {
        book_id: existing_book.id,
        book: { title: "조작한 제목", authors_text: "조작한 저자", isbn: "existing-001" }
      }
    }.to change(BookshelfEntry, :count).by(1)

    expect(existing_book.reload.attributes).to eq(original_attributes)
  end

  it "rejects missing and tampered search results without writing" do
    sign_in user
    token = search_result_token_for(title: "검증 실패 책", authors_text: "저자", isbn: "invalid-token-001")

    [ nil, "#{token}tampered" ].each do |invalid_token|
      expect {
        post bookshelf_entries_path, params: {
          search_result_token: invalid_token,
          book: { title: "조작한 책", isbn: "forged-002" }
        }
      }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count ] }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(book_search_path)
      expect(flash[:alert]).to eq(I18n.t("book_search.errors.invalid_result"))
    end
  end

  it "rejects expired and other users' search results" do
    sign_in user
    token = search_result_token_for(title: "만료된 검색 책", authors_text: "저자", isbn: "expired-001")

    travel_to(31.minutes.from_now) do
      expect {
        post bookshelf_entries_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, BookshelfEntry.count ] }
      expect(response).to redirect_to(book_search_path)
    end

    sign_out user
    sign_in book_friend
    expect {
      post bookshelf_entries_path, params: { search_result_token: token }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }
    expect(response).to redirect_to(book_search_path)
  end

  it "rolls back a new Book when the selected bookshelf is not owned" do
    other_bookshelf = book_friend.bookshelves.create!(name: "다른 사람 책장", visibility: :public)
    sign_in user
    token = search_result_token_for(title: "롤백할 책", authors_text: "저자", isbn: "rollback-001", url: "https://example.com/rollback-001")

    expect {
      post bookshelf_entries_path, params: {
        search_result_token: token,
        bookshelf_entry: { bookshelf_id: other_bookshelf.id }
      }
    }.not_to change { [ Book.count, UserBook.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:not_found)
  end

  it "does not add a book to another user's bookshelf" do
    unshelved_book = Book.create!(title: "아직 안 담은 책", authors_text: "저자")
    other_bookshelf = book_friend.bookshelves.create!(name: "다른 사람 책장", visibility: :public)
    sign_in user

    expect {
      post bookshelf_entries_path, params: {
        book_id: unshelved_book.id,
        bookshelf_entry: {
          bookshelf_id: other_bookshelf.id
        }
      }
    }.not_to change { [ user.user_books.count, user.bookshelf_entries.count ] }

    expect(response).to have_http_status(:not_found)
  end

  it "does not overwrite the bookshelf when an existing book is posted again" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    original_bookshelf = entry.bookshelf
    target_bookshelf = user.bookshelves.create!(name: "덮어쓰면 안 되는 책장", visibility: :private)
    sign_in user

    expect {
      post bookshelf_entries_path, params: {
        book_id: user_book.id,
        bookshelf_entry: {
          bookshelf_id: target_bookshelf.id
        }
      }
    }.not_to change(BookshelfEntry, :count)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
  end

  it "records added_to_shelf when a new book is added" do
    sign_in user
    token = search_result_token_for(title: "활동 기록 책", authors_text: "저자", isbn: "activity-001", url: "https://example.com/activity-001")

    expect {
      post bookshelf_entries_path, params: {
        search_result_token: token,
        bookshelf_entry: { status: :reading, sticker_definition_ids: [ sticker.id ] }
      }
    }.to change(BookActivity, :count).by(1)

    activity = BookActivity.last
    entry = BookshelfEntry.last
    expect(activity.action).to eq("added_to_shelf")
    expect(activity.user).to eq(user)
    expect(activity.book).to eq(entry.book)
    expect(activity.bookshelf_entry).to eq(entry)
    expect(activity.metadata).to eq({})
    expect(entry.user_book).to have_attributes(status: "reading", sticker_definitions: [ sticker ])
  end

  it "does not record added_to_shelf again or change reading selections on duplicate registration" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user

    expect {
      post bookshelf_entries_path, params: { book_id: user_book.id }
    }.not_to change(BookActivity, :count)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.status).to eq("reading")
    expect(entry.user_book.sticker_definition_ids).to eq([ sticker.id ])
  end

  it "does not record activity when an existing book is submitted through create with changes" do
    sign_in user

    expect {
      post bookshelf_entries_path, params: {
        book_id: user_book.id,
        bookshelf_entry: { status: :finished, sticker_definition_ids: [] }
      }
    }.not_to change(BookActivity, :count)

    expect(user.user_books.find_by!(book: user_book).status).to eq("finished")
  end

  it "updates a shelf entry status and stickers" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :finished,
          sticker_definition_ids: [ sticker.id ]
        }
      }
    }.to change(BookActivity, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.status).to eq("finished")
    expect(entry.user_book.sticker_definitions).to include(sticker)
    expect(BookActivity.last.metadata).to include(
      "from_status" => "reading",
      "to_status" => "finished",
      "added_sticker_definition_ids" => [ sticker.id ]
    )

    activity = BookActivity.last
    [ root_path, user_path(user) ].each do |path|
      get path
      expect(response.body).not_to include(%(id="book_activity_#{activity.id}"))
    end
  end

  it "moves the user's own shelf entry to another owned bookshelf" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "이동 대상 책장", visibility: :private)
    existing_target_book = Book.create!(title: "이미 대상에 있는 책", authors_text: "저자")
    user.bookshelf_entries.create!(book: existing_target_book, bookshelf: target_bookshelf)
    sign_in user

    expect {
      patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id }
    }.not_to change(BookshelfEntry, :count)

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: target_bookshelf.id))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
    expect(entry.position).to eq(2)
    expect(flash[:notice]).to include("이동 대상 책장")
  end

  it "returns to the book page when moving from the book context" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "책 상세 이동 대상", visibility: :private)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "book" }

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
    expect(flash[:notice]).to include("책 상세 이동 대상")
  end

  it "keeps the library sort when moving from the library context" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "이동 대상", visibility: :private)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "library", sort: "title" }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: target_bookshelf.id, sort: "title"))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
  end

  it "inserts a moved shelf entry before a target shelf entry" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "앞에 넣을 책장", visibility: :private)
    before_entry = user.bookshelf_entries.create!(book: Book.create!(title: "앞 기준 책", authors_text: "저자"), bookshelf: target_bookshelf)
    after_entry = user.bookshelf_entries.create!(book: Book.create!(title: "뒤 책", authors_text: "저자"), bookshelf: target_bookshelf)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: {
      expected_bookshelf_id: entry.bookshelf_id,
      bookshelf_id: target_bookshelf.id,
      before_entry_id: before_entry.id,
      return_to: "library",
      sort: "title"
    }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: target_bookshelf.id, sort: "manual"))
    expect(target_bookshelf.bookshelf_entries.order(:position).pluck(:id)).to eq([ entry.id, before_entry.id, after_entry.id ])
    expect(entry.reload.position).to eq(1)
    expect(before_entry.reload.position).to eq(2)
    expect(after_entry.reload.position).to eq(3)
  end

  it "rejects moving before another user's shelf entry" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "내 target 책장", visibility: :private)
    before_entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    original_bookshelf = entry.bookshelf
    sign_in user

    patch move_bookshelf_entry_path(entry), params: {
      expected_bookshelf_id: entry.bookshelf_id,
      bookshelf_id: target_bookshelf.id,
      before_entry_id: before_entry.id
    }

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
  end

  it "rejects using the moved entry itself as the insertion point" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: entry.bookshelf_id, before_entry_id: entry.id }, as: :json
    }.not_to change { entry.reload.attributes }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to be_present
  end

  it "rejects a move when its insertion point leaves the target bookshelf after lookup" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target = user.bookshelves.create!(name: "받을 책장")
    other = user.bookshelves.create!(name: "기준이 옮겨 간 책장")
    anchor = user.bookshelf_entries.create!(book: Book.create!(title: "이동 기준 책"), bookshelf: target)
    allow_any_instance_of(BookshelfEntry).to receive(:move_to_bookshelf!).and_wrap_original do |original, shelf, before_entry:|
      expect(before_entry.id).to eq(anchor.id)
      anchor.update!(bookshelf: other)
      original.call(shelf, before_entry:)
    end
    sign_in user

    expect {
      patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target.id, before_entry_id: anchor.id }, as: :json
    }.not_to change { entry.reload.attributes }

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.placement_conflict"))
    expect(anchor.reload.bookshelf).to eq(target)
    expect(target.bookshelf_entries.reload).to contain_exactly(anchor)
  end

  it "rejects moving before an entry outside the target bookshelf" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "삽입 target 책장", visibility: :private)
    other_bookshelf = user.bookshelves.create!(name: "다른 내 책장", visibility: :private)
    before_entry = user.bookshelf_entries.create!(book: Book.create!(title: "다른 책장 기준 책", authors_text: "저자"), bookshelf: other_bookshelf)
    original_bookshelf = entry.bookshelf
    sign_in user

    patch move_bookshelf_entry_path(entry), params: {
      expected_bookshelf_id: entry.bookshelf_id,
      bookshelf_id: target_bookshelf.id,
      before_entry_id: before_entry.id,
      return_to: "library"
    }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: original_bookshelf.id, sort: "manual"))
    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.placement_conflict"))
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
    expect(target_bookshelf.bookshelf_entries).to be_empty
  end

  it "omits invalid sort when moving from the library context" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "잘못된 보기 이동 대상", visibility: :private)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "library", view: "unknown", sort: "unknown" }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: target_bookshelf.id))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
  end

  it "changes only the bookshelf when moving a shelf entry" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    original_book_id = entry.book_id
    original_user_id = entry.user_id
    original_status = entry.user_book.status
    original_sticker_ids = entry.user_book.sticker_definition_ids
    target_bookshelf = user.bookshelves.create!(name: "책장 변경만 확인", visibility: :public)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id }

    entry.reload
    expect(entry.bookshelf_id).to eq(target_bookshelf.id)
    expect(entry.book_id).to eq(original_book_id)
    expect(entry.user_id).to eq(original_user_id)
    expect(entry.user_book.status).to eq(original_status)
    expect(entry.user_book.sticker_definition_ids).to match_array(original_sticker_ids)
  end

  it "rejects an outdated book-detail move and preserves the current placement" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    expected_id = entry.bookshelf_id
    current = user.bookshelves.create!(name: "Current shelf")
    destination = user.bookshelves.create!(name: "Destination")
    entry.move_to_bookshelf!(current)
    sign_in user

    expect do
      patch move_bookshelf_entry_path(entry), params: {
        expected_bookshelf_id: expected_id, bookshelf_id: destination.id, return_to: "book", tab: "reading"
      }
    end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }

    expect(response).to redirect_to(book_path(user_book, tab: "reading"))
    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.placement_conflict"))
  end

  it "requires a valid actual source even when the transfer panel context is present" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target = user.bookshelves.create!(name: "Destination")
    sign_in user

    [ nil, "#{entry.bookshelf_id}x", [ entry.bookshelf_id ], target.id ].each do |expected_id|
      expect do
        patch move_bookshelf_entry_path(entry), as: :json, params: {
          expected_bookshelf_id: expected_id, bookshelf_id: target.id, return_to: "library_transfer",
          source_bookshelf_id: entry.bookshelf_id, target_bookshelf_id: target.id
        }
      end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.placement_conflict"))
    end
  end

  it "inserts against the current destination after additions and reordering" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target = user.bookshelves.create!(name: "Changing destination")
    anchor = user.bookshelf_entries.create!(bookshelf: target, book: Book.create!(title: "Anchor"))
    other = user.bookshelf_entries.create!(bookshelf: target, book: Book.create!(title: "Other book"))
    previous_ids = target.bookshelf_entries.order(:position, :id).pluck(:id)
    BookshelfEntry.reorder_within!(bookshelf: target, ordered_ids: previous_ids.reverse, previous_ids:)
    added = user.bookshelf_entries.create!(bookshelf: target, book: Book.create!(title: "New destination book"))
    sign_in user

    patch move_bookshelf_entry_path(entry), as: :json, params: {
      expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target.id, before_entry_id: anchor.id
    }

    expect(response).to have_http_status(:ok)
    expect(target.bookshelf_entries.order(:position, :id).pluck(:id)).to eq([ other.id, entry.id, anchor.id, added.id ])
  end

  it "reports a deleted insertion point as rejected without changing either bookshelf" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target = user.bookshelves.create!(name: "Destination without anchor")
    anchor = user.bookshelf_entries.create!(bookshelf: target, book: Book.create!(title: "Removed anchor"))
    anchor.destroy!
    sign_in user

    expect do
      patch move_bookshelf_entry_path(entry), as: :json, params: {
        expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target.id, before_entry_id: anchor.id
      }
    end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.placement_conflict"))
  end

  it "does not move another user's shelf entry" do
    entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    target_bookshelf = user.bookshelves.create!(name: "내 이동 대상 책장", visibility: :public)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id }

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.bookshelf).to eq(book_friend.default_bookshelf)
  end

  it "does not move a shelf entry to another user's bookshelf" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_bookshelf = book_friend.bookshelves.create!(name: "다른 사용자 책장", visibility: :public)
    original_bookshelf = entry.bookshelf
    sign_in user

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: other_bookshelf.id }

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
  end

  it "rejects single and bulk moves to a deleted destination without changing placements" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    destination = user.bookshelves.create!(name: "Deleted move destination")
    destination_id = destination.id
    sign_in user

    delete bookshelf_path(destination_id)
    expect(response).to have_http_status(:see_other)
    expect(Bookshelf.exists?(destination_id)).to be(false)

    expect do
      patch move_bookshelf_entry_path(entry), as: :json, params: {
        bookshelf_id: destination_id, expected_bookshelf_id: entry.bookshelf_id
      }
    end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }
    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.placement_conflict"))

    expect do
      patch bulk_move_bookshelf_entries_path, params: {
        target_bookshelf_id: destination_id, source_bookshelf_id: entry.bookshelf_id, bookshelf_entry_ids: [ entry.id ]
      }
    end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }
    expect(response).to have_http_status(:not_found)
  end

  it "preserves the book show context and submitted stickers without saving an invalid update" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "실패 화면 선택 책장", visibility: :private)
    original = create_jjaek_with_books(legacy_source_kind: "book", books: [ user_book ], user: book_friend, content: "UPDATE_FAILURE_ORIGINAL", visibility: :book_friends)
    requote = create_legacy_book_requote(user: user, book: user_book, content: "UPDATE_FAILURE_REQUOTE", quoted_jjaek: original, visibility: :private_jjaek)
    private_original = create_jjaek_with_books(legacy_source_kind: "book", books: [ user_book ], user: stranger, content: "UPDATE_FAILURE_PRIVATE", visibility: :private_jjaek)
    group = Group.create!(name: "실패 화면 동아리", group_admin: book_friend, group_type: :public_group, lifecycle_status: :active)
    group_original = create_jjaek_with_books(legacy_source_kind: "book", books: [ user_book ], user: book_friend, group:, content: "UPDATE_FAILURE_GROUP")
    sign_in user

    get book_path(user_book)
    normal_page = Nokogiri::HTML(response.body)
    normal_timeline_ids = normal_page.css("article[id^='jjaek_']").map { |article| article["id"] }
    normal_bookshelf_ids = normal_page.css('input[type="radio"][name="bookshelf_id"]').map { |option| option["value"] }

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: { status: "invalid", sticker_definition_ids: [ sticker.id ] }
      }
    }.not_to change(BookActivity, :count)

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.css("article[id^='jjaek_']").map { |article| article["id"] }).to eq(normal_timeline_ids)
    expect(page.at_css("article#jjaek_#{original.id}")).to be_present
    [ requote, private_original, group_original ].each do |excluded|
      expect(page.at_css("article#jjaek_#{excluded.id}")).to be_nil
    end
    expect(response.body).to include(I18n.t("jjaeks.meta.requotes", count: 1))
    expect(page.css('input[type="radio"][name="bookshelf_id"]').map { |option| option["value"] }).to eq(normal_bookshelf_ids)
    expect(normal_bookshelf_ids).to contain_exactly(entry.bookshelf_id.to_s, target_bookshelf.id.to_s)
    expect(page.at_css('input[type="radio"][name="bookshelf_id"][checked]')["value"]).to eq(entry.bookshelf_id.to_s)
    expect(page.at_css("input[name='bookshelf_entry[sticker_definition_ids][]'][value='#{sticker.id}'][checked]")).to be_present
    expect(entry.reload.user_book.sticker_definition_ids).to be_empty
    entry.user_book.errors.add(:status, :inclusion)
    expect(page.text).to include(entry.user_book.errors.full_messages.to_sentence)
    expect(entry.reload.user_book.status).to eq("reading")
  end

  it "returns to the book page when a book-context move fails validation" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "실패 후 돌아갈 책장", visibility: :private)
    sign_in user
    allow_any_instance_of(BookshelfEntry).to receive(:move_to_bookshelf!) do |record|
      record.errors.add(:base, "이동 실패")
      raise ActiveRecord::RecordInvalid.new(record)
    end

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "book" }

    expect(response).to redirect_to(book_path(user_book))
    expect(flash[:alert]).to be_present

    original = entry.attributes
    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "book" },
          headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to eq("error" => "이동 실패")
    expect(entry.reload.attributes).to eq(original)
  end

  it "acknowledges asynchronous moves and order saves without redirecting the fetch" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    target_bookshelf = user.bookshelves.create!(name: "Async target", visibility: :private)
    target_entry = user.bookshelf_entries.create!(bookshelf: target_bookshelf, book: Book.create!(title: "Already in target"))
    sign_in user

    expect {
      patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target_bookshelf.id, return_to: "library_transfer" },
            headers: { "Accept" => "application/json" }
    }.not_to change(BookshelfEntry, :count)
    expect(response).to have_http_status(:ok)
    expect(response).not_to be_redirect
    location = response.parsed_body.fetch("location")
    expect(URI.parse(location).path).to eq(transfer_user_library_path(user))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
    get location
    notice = Nokogiri::HTML(response.body).at_css("#flash-messages [role='status']")
    expect(notice.text.strip).to eq(
      I18n.t("bookshelf_entries.notices.moved", bookshelf_name: target_bookshelf.name)
    )

    patch reorder_bookshelf_entries_path,
          params: { bookshelf_id: target_bookshelf.id, previous_bookshelf_entry_ids: [ target_entry.id, entry.id ], bookshelf_entry_ids: [ entry.id, target_entry.id ] },
          headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:no_content)
    expect(target_bookshelf.bookshelf_entries.order(:position, :id).pluck(:id)).to eq([ entry.id, target_entry.id ])
  end

  it "reorders the user's own shelf entries" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    second_book = Book.create!(title: "순서 변경 책", authors_text: "저자")
    second_entry = user.bookshelf_entries.create!(book: second_book, bookshelf: entry.bookshelf)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: entry.bookshelf_id,
      previous_bookshelf_entry_ids: [ entry.id, second_entry.id ],
      bookshelf_entry_ids: [ second_entry.id, entry.id ]
    }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: entry.bookshelf_id, sort: "manual"))
    expect(second_entry.reload.position).to eq(1)
    expect(entry.reload.position).to eq(2)
  end

  it "returns to the library after reordering shelf entries" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    second_book = Book.create!(title: "순서 변경 책 2", authors_text: "저자")
    second_entry = user.bookshelf_entries.create!(book: second_book, bookshelf: entry.bookshelf)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: entry.bookshelf_id,
      previous_bookshelf_entry_ids: [ entry.id, second_entry.id ],
      bookshelf_entry_ids: [ second_entry.id, entry.id ]
    }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: entry.bookshelf_id, sort: "manual"))
  end

  it "returns to the transfer screen when moving from transfer mode" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    source_bookshelf = entry.bookshelf
    target_bookshelf = user.bookshelves.create!(name: "이동 모드 대상", visibility: :private)
    ui_target_bookshelf = user.bookshelves.create!(name: "UI 대상 유지", visibility: :private)
    sign_in user

    patch move_bookshelf_entry_path(entry), params: {
      expected_bookshelf_id: entry.bookshelf_id,
      bookshelf_id: target_bookshelf.id,
      return_to: "library_transfer",
      source_bookshelf_id: source_bookshelf.id,
      target_bookshelf_id: ui_target_bookshelf.id
    }

    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: ui_target_bookshelf.id))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
  end

  it "bulk moves selected shelf entries to the target bookshelf in requested order" do
    source_bookshelf = user.default_bookshelf
    target_bookshelf = user.bookshelves.create!(name: "묶음 이동 대상", visibility: :private)
    existing_entry = user.bookshelf_entries.create!(book: Book.create!(title: "기존 대상 책", authors_text: "저자"), bookshelf: target_bookshelf)
    first_entry = user.bookshelf_entries.create!(book: Book.create!(title: "첫 번째 선택", authors_text: "저자"), bookshelf: source_bookshelf)
    second_entry = user.bookshelf_entries.create!(book: Book.create!(title: "두 번째 선택", authors_text: "저자"), bookshelf: source_bookshelf)
    sign_in user

    patch bulk_move_bookshelf_entries_path, params: {
      bookshelf_entry_ids: [ second_entry.id, first_entry.id, second_entry.id ],
      target_bookshelf_id: target_bookshelf.id,
      source_bookshelf_id: source_bookshelf.id
    }

    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id))
    expect(target_bookshelf.bookshelf_entries.order(:position).pluck(:id)).to eq([ existing_entry.id, second_entry.id, first_entry.id ])
    expect(second_entry.reload.position).to eq(2)
    expect(first_entry.reload.position).to eq(3)
  end

  it "makes a bulk move within the same bookshelf a no-op" do
    target_bookshelf = user.bookshelves.create!(name: "이미 있는 대상", visibility: :private)
    first = user.bookshelf_entries.create!(book: Book.create!(title: "이미 대상 1"), bookshelf: target_bookshelf)
    second = user.bookshelf_entries.create!(book: Book.create!(title: "이미 대상 2"), bookshelf: target_bookshelf)
    sign_in user

    expect do
      patch bulk_move_bookshelf_entries_path, params: {
        bookshelf_entry_ids: [ second.id, first.id ],
        source_bookshelf_id: target_bookshelf.id,
        target_bookshelf_id: target_bookshelf.id
      }
    end.not_to change { target_bookshelf.bookshelf_entries.order(:id).map(&:attributes) }

    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: target_bookshelf.id, target_bookshelf_id: target_bookshelf.id))
    expect(flash[:notice]).to eq(I18n.t("bookshelf_entries.notices.bulk_moved", count: 0, bookshelf_name: target_bookshelf.name))
  end

  it "opens the target bookshelf as source after mobile bulk move" do
    source_bookshelf = user.default_bookshelf
    target_bookshelf = user.bookshelves.create!(name: "모바일 이동 대상", visibility: :private)
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    patch bulk_move_bookshelf_entries_path, params: {
      bookshelf_entry_ids: [ entry.id ],
      target_bookshelf_id: target_bookshelf.id,
      source_bookshelf_id: source_bookshelf.id,
      return_to_target_as_source: "1"
    }

    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: target_bookshelf.id))
    expect(entry.reload.bookshelf).to eq(target_bookshelf)
  end

  it "rejects bulk moving when another user's shelf entry id is included" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    target_bookshelf = user.bookshelves.create!(name: "내 묶음 대상", visibility: :private)
    original_bookshelf = entry.bookshelf
    sign_in user

    patch bulk_move_bookshelf_entries_path, params: {
      bookshelf_entry_ids: [ entry.id, other_entry.id ],
      source_bookshelf_id: original_bookshelf.id,
      target_bookshelf_id: target_bookshelf.id
    }

    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.placement_conflict"))
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
    expect(target_bookshelf.bookshelf_entries).to be_empty
    expect(other_entry.reload.bookshelf).to eq(book_friend.default_bookshelf)
  end

  it "rejects bulk moving to another user's bookshelf" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_bookshelf = book_friend.bookshelves.create!(name: "남의 묶음 대상", visibility: :private)
    original_bookshelf = entry.bookshelf
    sign_in user

    patch bulk_move_bookshelf_entries_path, params: {
      bookshelf_entry_ids: [ entry.id ],
      source_bookshelf_id: original_bookshelf.id,
      target_bookshelf_id: other_bookshelf.id
    }

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.bookshelf).to eq(original_bookshelf)
  end

  it "rejects bulk moving from another user's bookshelf" do
    entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    sign_in user

    expect do
      patch bulk_move_bookshelf_entries_path, params: {
        bookshelf_entry_ids: [ entry.id ],
        source_bookshelf_id: entry.bookshelf_id,
        target_bookshelf_id: user.default_bookshelf.id
      }
    end.not_to change { entry.reload.attributes }

    expect(response).to have_http_status(:not_found)
  end

  %w[moved deleted malformed missing_source].each do |scenario|
    it "rejects the whole bulk move when the selection is #{scenario}" do
      entry = user.bookshelf_entries.find_by!(book: user_book)
      source = entry.bookshelf
      target = user.bookshelves.create!(name: "Bulk destination")
      changed = user.bookshelf_entries.create!(bookshelf: source, book: Book.create!(title: "Changed selection"))
      ids = [ entry.id, changed.id ]
      case scenario
      when "moved" then changed.move_to_bookshelf!(target)
      when "deleted" then changed.destroy!
      when "malformed" then ids << "#{entry.id}x"
      end
      sign_in user

      expect do
        patch bulk_move_bookshelf_entries_path, params: {
          return_to: "library_organize", source_bookshelf_id: (source.id unless scenario == "missing_source"),
          target_bookshelf_id: target.id, bookshelf_entry_ids: ids
        }, headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
      end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(transfer_user_library_path(user, mode: "organize", source_bookshelf_id: (source.id unless scenario == "missing_source")))
      expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.placement_conflict"))
    end
  end

  it "rejects reordering another user's bookshelf" do
    bookshelf = book_friend.default_bookshelf
    entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: bookshelf.id,
      previous_bookshelf_entry_ids: [ entry.id ],
      bookshelf_entry_ids: [ entry.id ]
    }

    expect(response).to have_http_status(:unprocessable_content)
  end

  it "rejects reordering when another user's entry id is included" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: entry.bookshelf_id,
      previous_bookshelf_entry_ids: [ entry.id ],
      bookshelf_entry_ids: [ entry.id, other_entry.id ]
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.position).to eq(1)
  end

  it "rejects reordering when another owned bookshelf entry id is included" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_bookshelf = user.bookshelves.create!(name: "다른 내 책장", visibility: :public)
    other_book = Book.create!(title: "다른 내 책장 책", authors_text: "저자")
    other_entry = user.bookshelf_entries.create!(book: other_book, bookshelf: other_bookshelf)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: entry.bookshelf_id,
      previous_bookshelf_entry_ids: [ entry.id ],
      bookshelf_entry_ids: [ entry.id, other_entry.id ]
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.position).to eq(1)
  end

  it "rejects reordering when an entry id is missing" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    second_book = Book.create!(title: "누락 확인 책", authors_text: "저자")
    second_entry = user.bookshelf_entries.create!(book: second_book, bookshelf: entry.bookshelf)
    sign_in user

    patch reorder_bookshelf_entries_path, params: {
      bookshelf_id: entry.bookshelf_id,
      previous_bookshelf_entry_ids: [ entry.id, second_entry.id ],
      bookshelf_entry_ids: [ entry.id ]
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.position).to eq(1)

    original_order = entry.bookshelf.bookshelf_entries.order(:position, :id).pluck(:id)
    patch reorder_bookshelf_entries_path, params: { bookshelf_id: entry.bookshelf_id, previous_bookshelf_entry_ids: original_order, bookshelf_entry_ids: [ entry.id ] },
          headers: { "Accept" => "application/json" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.reorder_failed"))
    expect(entry.bookshelf.bookshelf_entries.order(:position, :id).pluck(:id)).to eq(original_order)
  end

  it "allows consecutive reorders and rejects a stale snapshot with the same members" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    shelf = entry.bookshelf
    second = user.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "Second book"))
    third = user.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "Third book"))
    original = [ entry.id, second.id, third.id ]
    next_order = original.rotate
    saved = next_order.rotate
    sign_in user

    [ [ original, next_order ], [ next_order, saved ] ].each do |previous, ordered|
      patch reorder_bookshelf_entries_path, as: :json, params: {
        bookshelf_id: shelf.id, previous_bookshelf_entry_ids: previous, bookshelf_entry_ids: ordered
      }
      expect(response).to have_http_status(:no_content)
      expect(shelf.bookshelf_entries.order(:position, :id).pluck(:id)).to eq(ordered)
    end

    [ next_order, saved ].each do |ordered|
      expect do
        patch reorder_bookshelf_entries_path, as: :json, params: {
          bookshelf_id: shelf.id, previous_bookshelf_entry_ids: original, bookshelf_entry_ids: ordered
        }
      end.not_to change { shelf.bookshelf_entries.order(:id).map(&:attributes) }
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => I18n.t("bookshelf_entries.alerts.placement_conflict"))
    end
  end

  %w[added removed moved].each do |change|
    it "does not reorder when a book was #{change} after the list was loaded" do
      entry = user.bookshelf_entries.find_by!(book: user_book)
      shelf = entry.bookshelf
      second = user.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "Second member"))
      original = [ entry.id, second.id ]
      case change
      when "added" then user.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "New member"))
      when "removed" then second.destroy!
      when "moved" then second.move_to_bookshelf!(user.bookshelves.create!(name: "Another shelf"))
      end
      sign_in user

      expect do
        patch reorder_bookshelf_entries_path, as: :json, params: {
          bookshelf_id: shelf.id, previous_bookshelf_entry_ids: original, bookshelf_entry_ids: original.reverse
        }
      end.not_to change { user.bookshelf_entries.order(:id).map(&:attributes) }
      expect(response).to have_http_status(:conflict)
    end
  end

  it "rejects missing, malformed or duplicated reorder IDs without changing positions" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    shelf = entry.bookshelf
    second = user.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "Second member"))
    ids = [ entry.id, second.id ]
    sign_in user

    [ [ nil, ids ], [ ids, nil ], [ entry.id, ids ], [ ids, { id: entry.id } ],
      [ [ "#{entry.id}x", second.id ], ids ], [ ids, [ "#{second.id}x", entry.id ] ],
      [ [ entry.id, entry.id ], ids ], [ ids, [ second.id, second.id ] ] ].each do |previous, ordered|
      expect do
        patch reorder_bookshelf_entries_path, as: :json, params: {
          bookshelf_id: shelf.id, previous_bookshelf_entry_ids: previous, bookshelf_entry_ids: ordered
        }
      end.not_to change { shelf.bookshelf_entries.order(:id).map(&:attributes) }
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "records a shelf entry status change once" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :finished,
          sticker_definition_ids: []
        }
      }
    }.to change(BookActivity, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.status).to eq("finished")
  end

  it "allows a shelf entry status to be cleared" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    patch bookshelf_entry_path(entry), params: {
      bookshelf_entry: {
        status: "",
        sticker_definition_ids: []
      }
    }

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.status).to be_nil
  end

  it "records a shelf entry status clear once" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: "",
          sticker_definition_ids: []
        }
      }
    }.to change(BookActivity, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.status).to be_nil
  end

  it "does not record activity when the same status is saved again" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :reading,
          sticker_definition_ids: []
        }
      }
    }.not_to change(BookActivity, :count)
  end

  it "records a sticker addition once" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :reading,
          sticker_definition_ids: [ sticker.id ]
        }
      }
    }.to change(BookActivity, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.sticker_definition_ids).to eq([ sticker.id ])
  end

  it "records a sticker removal once" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :reading,
          sticker_definition_ids: []
        }
      }
    }.to change(BookActivity, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    expect(entry.reload.user_book.sticker_definition_ids).to be_empty
  end

  it "does not record activity when the sticker list is unchanged" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: {
          status: :reading,
          sticker_definition_ids: [ sticker.id ]
        }
      }
    }.not_to change(BookActivity, :count)
  end

  it "does not record activity when a shelf entry save fails" do
    sign_in user
    token = search_result_token_for(title: "저장 실패 책", authors_text: "저자", isbn: "activity-invalid", url: "https://example.com/activity-invalid")

    expect {
      post bookshelf_entries_path, params: {
        search_result_token: token,
        bookshelf_entry: {
          status: "not_a_status",
          sticker_definition_ids: []
        }
      }
    }.not_to change { [ Book.count, UserBook.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to redirect_to(book_search_path)
  end

  it "saves status through JSON without replacing attached stickers" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: { bookshelf_entry: { status: "finished" } }, as: :json
    }.to change(BookActivity, :count).by(1)

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("status" => "finished", "sticker_definition_ids" => [ sticker.id ])
    expect(entry.reload.user_book.sticker_definition_ids).to eq([ sticker.id ])
  end

  it "saves the selected sticker set while preserving status" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    other_sticker = StickerDefinition.create!(key: "autosave_other", name: "다른 스티커")
    entry.user_book.sticker_definitions << other_sticker
    sign_in user

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: { status: :reading, sticker_definition_ids: [ sticker.id, other_sticker.id ] }
      }, as: :json
    }.to change(BookActivity, :count).by(1)
    expect(response).to have_http_status(:ok)
    expect(entry.reload.user_book.sticker_definition_ids).to match_array([ sticker.id, other_sticker.id ])

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: { status: :reading, sticker_definition_ids: [ other_sticker.id ] }
      }, as: :json
    }.to change(BookActivity, :count).by(1)
    expect(response).to have_http_status(:ok)

    expect(entry.reload.user_book.status).to eq("reading")
    expect(entry.user_book.sticker_definition_ids).to eq([ other_sticker.id ])
  end

  it "makes the same sticker set idempotent" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    sign_in user

    expect {
      2.times do
        patch bookshelf_entry_path(entry), params: {
          bookshelf_entry: { status: :reading, sticker_definition_ids: [ sticker.id ] }
        }, as: :json
        expect(response).to have_http_status(:ok)
      end
    }.to change(BookActivity, :count).by(1)
    expect(entry.reload.user_book.user_book_stickers.where(sticker_definition: sticker).count).to eq(1)

    expect {
      2.times do
        patch bookshelf_entry_path(entry), params: {
          bookshelf_entry: { status: :reading, sticker_definition_ids: [] }
        }, as: :json
        expect(response).to have_http_status(:ok)
      end
    }.to change(BookActivity, :count).by(1)
    expect(entry.reload.user_book.sticker_definition_ids).to be_empty
  end

  it "rolls back state, stickers, and activity when activity recording fails" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    original = create_jjaek_with_books(legacy_source_kind: "book", books: [ user_book ], user: user, content: "READING_FAILURE_QUOTE")
    sign_in user
    failed_activity = BookActivity.new
    failed_activity.errors.add(:base, "recording failed")
    allow(BookActivities::RecordBookshelfEntryChange).to receive(:call) do |bookshelf_entry:, **_options|
      bookshelf_entry.book_activities.create!(user:, book: user_book, action: :bookshelf_entry_updated)
      raise ActiveRecord::RecordInvalid.new(failed_activity)
    end

    expect {
      patch bookshelf_entry_path(entry), params: {
        quote_id: original.id,
        bookshelf_entry: { status: :finished, sticker_definition_ids: [ sticker.id ] }
      }
    }.not_to change(BookActivity, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.user_book.status).to eq("reading")
    expect(entry.user_book.sticker_definition_ids).to be_empty
    page = Nokogiri::HTML(response.body)
    dialog = page.at_css("#book-reading-dialog")
    expect(dialog.ancestors("[data-book-modal-auto-open-value='true']")).not_to be_empty
    form = dialog.at_css("form[action='#{bookshelf_entry_path(entry)}']")
    expect(form).to be_present
    expect(form.at_css("input[name='bookshelf_entry[status]'][checked]")["value"]).to eq("finished")
    expect(form.at_css("input[name='bookshelf_entry[sticker_definition_ids][]'][value='#{sticker.id}'][checked]")).to be_present
    expect(form.at_css("[role='alert']").text).to include("recording failed")
    expect(form.at_css("input[name='quote_id']")).to be_nil
    expect(original.reload.content).to eq("READING_FAILURE_QUOTE")
  end

  it "preserves submitted status and sticker clearing when activity recording fails" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user
    failed_activity = BookActivity.new
    failed_activity.errors.add(:base, "recording failed")
    allow(BookActivities::RecordBookshelfEntryChange).to receive(:call).and_raise(ActiveRecord::RecordInvalid.new(failed_activity))

    expect {
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: { status: "", sticker_definition_ids: [ "" ] }
      }
    }.not_to change(BookActivity, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(entry.reload.user_book.status).to eq("reading")
    expect(entry.user_book.sticker_definition_ids).to eq([ sticker.id ])
    dialog = Nokogiri::HTML(response.body).at_css("#book-reading-dialog")
    expect(dialog.ancestors("[data-book-modal-auto-open-value='true']")).not_to be_empty
    expect(dialog.at_css("input[name='bookshelf_entry[status]'][checked]")["value"]).to eq("")
    expect(dialog.css("input[type='checkbox'][checked]")).to be_empty
    expect(dialog.at_css("[role='alert']").text).to include("recording failed")
  end

  it "returns saved state and an error without persisting an invalid update" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    entry.user_book.sticker_definitions << sticker
    sign_in user

    patch bookshelf_entry_path(entry), params: { bookshelf_entry: { status: "invalid", sticker_definition_ids: [] } }, as: :json

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["error"]).to be_present
    expect(response.parsed_body).to include("status" => "reading", "sticker_definition_ids" => [ sticker.id ])
    expect(entry.reload.user_book.status).to eq("reading")
    expect(entry.user_book.sticker_definition_ids).to eq([ sticker.id ])
  end

  it "does not update another user's shelf entry" do
    entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    sign_in user

    patch bookshelf_entry_path(entry), params: {
      bookshelf_entry: { status: :wish, sticker_definition_ids: [ sticker.id ] }
    }, as: :json

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.user_book.status).to eq("wish")
    expect(entry.reload.user_book.sticker_definition_ids).to be_empty
  end

  it "preserves reading and activity history and reuses the reading record when the book is shelved again" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    reading_record = entry.user_book
    reading_record.sticker_definitions << sticker
    sticker_link = reading_record.user_book_stickers.find_by!(sticker_definition: sticker)
    addition = entry.book_activities.create!(user: user, book: user_book, action: :added_to_shelf)
    old_change = entry.book_activities.create!(user: user, book: user_book, action: :status_changed, metadata: { to_status: "reading" })
    other_entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    other_activity = other_entry.book_activities.create!(user: book_friend, book: friend_book, action: :added_to_shelf)
    target_shelf = user.bookshelves.create!(name: "다시 담을 책장", visibility: :private)
    sign_in user

    expect { delete bookshelf_entry_path(entry) }.not_to change(BookActivity, :count)

    expect(response).to redirect_to(user_library_path(user))
    expect(BookshelfEntry.exists?(entry.id)).to be(false)
    expect(reading_record.reload).to have_attributes(status: "reading", user_book_stickers: [ sticker_link ])
    expect(addition.reload).to have_attributes(bookshelf_entry_id: nil, action: "added_to_shelf")
    expect(old_change.reload).to have_attributes(bookshelf_entry_id: nil, action: "status_changed", metadata: { "to_status" => "reading" })
    expect(other_activity.reload.bookshelf_entry).to eq(other_entry)
    expect(Book.exists?(user_book.id)).to be(true)

    expect {
      post bookshelf_entries_path, params: {
        book_id: user_book.id,
        bookshelf_entry: { bookshelf_id: target_shelf.id, status: :finished, sticker_definition_ids: [] }
      }
    }.to change(BookActivity, :count).by(1).and change(BookshelfEntry, :count).by(1)

    expect(response).to redirect_to(book_path(user_book))
    new_entry = user.bookshelf_entries.find_by!(book: user_book)
    expect(new_entry).to have_attributes(bookshelf: target_shelf, user_book: reading_record)
    expect(new_entry.user_book).to have_attributes(status: "reading", user_book_stickers: [ sticker_link ])
    expect(BookActivity.last).to have_attributes(action: "added_to_shelf", bookshelf_entry: new_entry)
    expect(BookActivity.where(id: [ addition.id, old_change.id ]).pluck(:bookshelf_entry_id)).to eq([ nil, nil ])
  end

  it "returns to the same transfer shelves after removing a card from the target panel" do
    source_bookshelf = user.default_bookshelf
    target_bookshelf = user.bookshelves.create!(name: "Target panel")
    entry = user.bookshelf_entries.create!(book: Book.create!(title: "Remove from target"), bookshelf: target_bookshelf)
    sign_in user

    delete bookshelf_entry_path(entry), params: {
      return_to: "library_transfer", source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id
    }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id))
    expect(target_bookshelf.bookshelf_entries).to be_empty
  end

  it "rejects a stale information card and removes only from the book's current shelf" do
    source_bookshelf = user.default_bookshelf
    target_bookshelf = user.bookshelves.create!(name: "Target panel")
    entry = user.bookshelf_entries.create!(book: Book.create!(title: "Card book"), bookshelf: target_bookshelf)
    transfer_params = {
      return_to: "library_transfer", source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id
    }
    sign_in user
    # Establish the session before the stale DELETE raises and skips the session commit.
    transfer_path = transfer_user_library_path(user, source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id)
    get transfer_path
    expect(response).to have_http_status(:ok)

    delete bookshelf_entry_path(entry), params: { **transfer_params, bookshelf_id: source_bookshelf.id }

    expect(response).to have_http_status(:not_found)
    expect(entry.reload.bookshelf).to eq(target_bookshelf)

    delete bookshelf_entry_path(entry), params: { **transfer_params, bookshelf_id: target_bookshelf.id }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(transfer_path)
    expect(flash[:notice]).to eq(I18n.t("bookshelf_entries.notices.destroyed"))
    expect(BookshelfEntry.exists?(entry.id)).to be(false)
    expect(entry.user_book.reload).to be_persisted
  end

  it "reports a failed information-card removal and returns to the same library shelf and sort" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    allow_any_instance_of(BookshelfEntry).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed)
    sign_in user

    delete bookshelf_entry_path(entry), params: { return_to: "library", bookshelf_id: entry.bookshelf_id, sort: "title" }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: entry.bookshelf_id, sort: "title"))
    expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.destroy_failed"))
    expect(entry.reload.user_book.status).to eq("reading")
  end

  it "removes selected placements together and returns to the same transfer shelves" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    second_entry = user.bookshelf_entries.create!(book: Book.create!(title: "Second selected book"))
    source_bookshelf = entry.bookshelf
    target_bookshelf = user.bookshelves.create!(name: "Transfer target")
    unselected = user.bookshelf_entries.create!(book: Book.create!(title: "Unselected book"), bookshelf: source_bookshelf)
    reading_record = entry.user_book
    reading_record.sticker_definitions << sticker
    activity = entry.book_activities.create!(user:, book: user_book, action: :added_to_shelf)
    post_with_book = create_jjaek_with_books(legacy_source_kind: "book", user:, books: [ user_book ], content: "Keep this attachment")
    sign_in user

    expect {
      delete bulk_destroy_bookshelf_entries_path, params: {
        source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id,
        bookshelf_entry_ids: [ entry.id, second_entry.id ]
      }
    }.to change(BookshelfEntry, :count).by(-2)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(transfer_user_library_path(user, source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id))
    expect(source_bookshelf.bookshelf_entries).to contain_exactly(unselected)
    expect(reading_record.reload).to have_attributes(status: "reading", sticker_definitions: [ sticker ])
    expect(second_entry.user_book.reload).to be_persisted
    expect(activity.reload.bookshelf_entry_id).to be_nil
    expect(post_with_book.reload.attached_books).to contain_exactly(user_book)
  end

  it "rejects a whole removal when any selected placement is foreign, stale or malformed" do
    entry = user.bookshelf_entries.find_by!(book: user_book)
    foreign_entry = book_friend.bookshelf_entries.find_by!(book: friend_book)
    other_shelf = user.bookshelves.create!(name: "Different shelf")
    moved_entry = user.bookshelf_entries.create!(book: Book.create!(title: "Already moved book"), bookshelf: other_shelf)
    sign_in user

    [ foreign_entry.id, moved_entry.id, BookshelfEntry.maximum(:id) + 1, "#{entry.id}x" ].each do |invalid_id|
      expect {
        delete bulk_destroy_bookshelf_entries_path, params: {
          source_bookshelf_id: entry.bookshelf_id, bookshelf_entry_ids: [ entry.id, invalid_id ]
        }
      }.not_to change(BookshelfEntry, :count)

      expect(response).to have_http_status(:not_found),
        "invalid_id=#{invalid_id.inspect}, " \
        "foreign=#{foreign_entry.id}, moved=#{moved_entry.id}, " \
        "status=#{response.status}, " \
        "location=#{response.location.inspect}, " \
        "notice=#{flash[:notice].inspect}, alert=#{flash[:alert].inspect}"
    end
  end

  it "returns to the organizer and restores placements and activity links if bulk removal fails" do
    first_entry = user.bookshelf_entries.find_by!(book: user_book)
    second_entry = user.bookshelf_entries.create!(book: Book.create!(title: "Second rollback book"))
    activities = [ first_entry, second_entry ].to_h do |entry|
      [ entry.id, entry.book_activities.create!(user:, book: entry.book, action: :added_to_shelf) ]
    end
    sign_in user
    removed = []
    allow_any_instance_of(BookshelfEntry).to receive(:destroy!).and_wrap_original do |original|
      raise ActiveRecord::RecordNotDestroyed if removed.any?

      original.call
      entry_id = original.receiver.id
      expect(BookshelfEntry.exists?(entry_id)).to be(false)
      expect(activities.fetch(entry_id).reload.bookshelf_entry_id).to be_nil
      removed << entry_id
    end

    expect {
      delete bulk_destroy_bookshelf_entries_path, params: {
        return_to: "library_organize", source_bookshelf_id: first_entry.bookshelf_id,
        bookshelf_entry_ids: [ first_entry.id, second_entry.id ]
      }
    }.not_to change(BookshelfEntry, :count)

    expect(removed.size).to eq(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(transfer_user_library_path(user, mode: "organize", source_bookshelf_id: first_entry.bookshelf_id))
    expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.bulk_destroy_failed"))
    activities.each do |entry_id, activity|
      expect(activity.reload.bookshelf_entry_id).to eq(entry_id)
    end
    expect(first_entry.bookshelf.bookshelf_entries).to contain_exactly(first_entry, second_entry)
  end

  def search_result_token_for(title:, authors_text:, publisher: "", thumbnail: nil, isbn: "", contents_excerpt: "", url: "")
    result = { title:, authors_text:, publisher:, thumbnail:, isbn:, contents_excerpt:, url: }
    allow(BookSearches::SearchService).to receive(:call).with(query: title, page: 1).and_return(
      results: [ result ], meta: { total_count: 1, pageable_count: 1, is_end: true }
    )
    get book_search_path, params: { query: title }

    Nokogiri::HTML(response.body).at_css('input[name="search_result_token"]')["value"]
  end
end
