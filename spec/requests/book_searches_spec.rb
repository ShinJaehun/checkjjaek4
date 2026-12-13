require "rails_helper"

RSpec.describe "BookSearches", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "book-search@example.com", password: "password123!", password_confirmation: "password123!") }

  it "redirects guests to sign in" do
    get book_search_path

    expect(response).to redirect_to(new_user_session_path)
  end

  it "shows search results to a signed-in user" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "미움받을 용기", page: 1).and_return(
      {
        results: [
          {
            title: "미움받을 용기",
            authors_text: "기시미 이치로, 고가 후미타케",
            publisher: "인플루엔셜",
            thumbnail: nil,
            isbn: "8996991341 9788996991342",
            contents_excerpt: "소개",
            url: "https://example.com"
          }
        ],
        meta: { total_count: 1, pageable_count: 1, is_end: true }
      }
    )

    get book_search_path, params: { query: "미움받을 용기" }

    expect(response.body).to include("미움받을 용기")
    expect(response.body).to include("기시미 이치로, 고가 후미타케")
    expect(response.body).to include("책 상세 보기")
    expect(response.body).to include("/books/lookup")
    expect(response.body).not_to include(">상세 보기<")
    expect(response.body).to include(I18n.t("book_search.pagination.page", page: 1))
    expect(response.body).not_to include(%(name="page"))
    card = Nokogiri::HTML(response.body).at_css("main article")
    expect(card.at_css("dialog")).to be_nil
    expect(card.at_css("form")["action"]).to eq(bookshelf_entries_path)
    expect(card.at_css("input[name='bookshelf_entry[bookshelf_id]']")).to be_nil
  end

  it "shows one result list with local and external books and removes matching duplicates" do
    book = Book.create!(title: "Unified local", external_url: "https://example.com/unified-local")
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: book.title, url: book.external_url },
                 { title: "Unified external", url: "https://example.com/unified-external" } ],
      meta: { pageable_count: 999, is_end: false }
    )

    get book_search_path, params: { query: "Unified" }

    page = Nokogiri::HTML(response.body)
    lists = page.css("section[aria-label='#{I18n.t("book_search.results.title")}']")
    expect(lists.size).to eq(1)
    expect(lists.first.css("article h3").map(&:text)).to eq([ book.title, "Unified external" ])
    expect(page.text).not_to include(I18n.t("search_ui.local_results"))
    expect(page.text).not_to include(I18n.t("book_search.results.meta", count: 999))
    expect(page.text).to include(I18n.t("book_search.pagination.next"))
  end

  it "offers a separate radio selection dialog per card when the user has multiple bookshelves" do
    shelf = user.bookshelves.create!(name: "읽을 책장", visibility: :private)
    Book.create!(title: "책장 선택 내부 책")
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "책장 선택", page: 1).and_return(
      {
        results: [
          {
            title: "책장 선택",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "9780000000099",
            contents_excerpt: "소개",
            url: "https://example.com/select-shelf"
          }
        ],
        meta: { total_count: 1, pageable_count: 1, is_end: true }
      }
    )

    get book_search_path, params: { query: "책장 선택" }

    page = Nokogiri::HTML(response.body)
    cards = page.css("main article")
    expect(cards.size).to eq(2)
    dialog_ids = cards.map do |card|
      dialog = card.at_css("dialog")
      expect(dialog["open"]).to be_nil
      expect(dialog.at_css("h2").text).to eq(I18n.t("book_search.actions.add_to_shelf"))
      expect(card.at_css("button[aria-haspopup='dialog']")["aria-controls"]).to eq(dialog["id"])
      expect(dialog.at_css("form")["method"]).to eq("post")
      expect(dialog.at_css("form")["action"]).to eq(bookshelf_entries_path)
      expect(dialog.at_css("legend").text).to eq(I18n.t("bookshelf_entries.form.target_bookshelf"))
      radios = dialog.css("input[type='radio'][name='bookshelf_entry[bookshelf_id]']")
      expect(radios.map { |radio| radio["value"] }).to eq([ user.default_bookshelf.id.to_s, shelf.id.to_s ])
      expect(dialog.at_css("input[type='radio'][checked]")["value"]).to eq(user.default_bookshelf.id.to_s)
      expect(dialog.text).to include(shelf.name)
      expect(card.css("select")).to be_empty
      dialog["id"]
    end
    expect(dialog_ids.uniq.size).to eq(cards.size)
    radio_ids = page.css("main article input[type='radio']").map { |radio| radio["id"] }
    expect(radio_ids.uniq.size).to eq(radio_ids.size)
  end

  it "marks a search result already in the current user's shelf" do
    book = Book.create!(
      title: "이미 담긴 책",
      authors_text: "저자",
      isbn: "9780000000001",
      external_url: "https://example.com/already"
    )
    user.bookshelf_entries.create!(book:)
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "이미 담긴 책", page: 1).and_return(
      {
        results: [
          {
            title: "이미 담긴 책",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "9780000000001",
            contents_excerpt: "소개",
            url: "https://example.com/already"
          }
        ],
        meta: { total_count: 1, pageable_count: 1, is_end: true }
      }
    )

    expect {
      get book_search_path, params: { query: "이미 담긴 책" }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }

    expect(response.body).to include(I18n.t("book_search.actions.in_shelf"))
    expect(response.body).not_to include(I18n.t("book_search.actions.add_to_shelf"))
    expect(response.body).to include(book_path(book))
    expect(response.body).not_to include("/books/lookup")
    expect(Nokogiri::HTML(response.body).at_css("main article button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_shelf"))
  end

  it "uses the actual owned bookshelf name for both local and external matches" do
    shelf = user.bookshelves.create!(name: "실제로 담긴 책장", visibility: :private)
    book = Book.create!(title: "Named shelf book", isbn: "9788996991342")
    user.bookshelf_entries.create!(book: book, bookshelf: shelf)
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "External alias", isbn: "8996991341" } ], meta: { is_end: true }
    )

    [ "Named shelf", "External alias" ].each do |query|
      get book_search_path, params: { query: query }
      card = Nokogiri::HTML(response.body).at_css("main article")
      expect(card.at_css("button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name))
      expect(card.at_css("form")).to be_nil
      expect(card.at_css("dialog")).to be_nil
      expect(card.at_css("a")["href"]).to start_with(book_path(book))
    end
  end

  it "marks an ISBN-10 result when the matching ISBN-13 Book is already shelved" do
    book = Book.create!(title: "ISBN 책", isbn: "9788996991342")
    user.bookshelf_entries.create!(book:)
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ {
        title: "ISBN-10 검색", authors_text: "저자", publisher: "", thumbnail: nil,
        isbn: "8996991341", contents_excerpt: "", url: nil
      } ], meta: { total_count: 1, pageable_count: 1, is_end: true }
    )

    get book_search_path, params: { query: "ISBN-10 검색" }

    expect(response.body).to include(I18n.t("book_search.actions.in_shelf"), book_path(book))
    expect(response.body).not_to include("/books/lookup")
  end

  it "leaves conflicting identifiers unlinked and still marks a URL-only match" do
    isbn_book = Book.create!(title: "ISBN 책", isbn: "9788996991342")
    url_book = Book.create!(title: "URL 책", external_url: "https://example.com/url-only")
    user.bookshelf_entries.create!(book: isbn_book)
    user.bookshelf_entries.create!(book: url_book)
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "충돌 검색 결과", isbn: "8996991341", url: url_book.external_url },
                 { title: "URL 검색 결과", url: url_book.external_url } ],
      meta: { is_end: true }
    )

    get book_search_path, params: { query: "외부 검색" }

    conflict_card, url_card = Nokogiri::HTML(response.body).css("main article").to_a
    expect(conflict_card.at_css("a")["href"]).to start_with(lookup_books_path)
    expect(conflict_card.text).not_to include(I18n.t("book_search.actions.in_shelf"))
    expect(url_card.at_css("a")["href"]).to start_with(book_path(url_book))
    expect(url_card.at_css("button[disabled]").text.strip).to eq(I18n.t("book_search.actions.in_shelf"))
  end

  it "offers to add a Book shelved only by another user and reuses it on registration" do
    other_user = User.create!(name: "Other", email: "other-book-search@example.com", password: "password123!", password_confirmation: "password123!")
    book = Book.create!(
      title: "다른 사람 책",
      authors_text: "저자",
      isbn: "9780000000002",
      external_url: "https://example.com/other"
    )
    other_entry = other_user.bookshelf_entries.create!(book:)
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).and_return(
      {
        results: [
          {
            title: "외부 검색에 나온 책",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "9780000000002",
            contents_excerpt: "소개",
            url: "https://example.com/other"
          }
        ],
        meta: { total_count: 1, pageable_count: 1, is_end: true }
      }
    )

    get book_search_path, params: { query: "다른 사람 책" }

    expect(response.body).to include(I18n.t("book_search.actions.add_to_shelf"))
    expect(response.body).not_to include(I18n.t("book_search.actions.in_shelf"))

    get book_search_path, params: { query: "외부 검색에 나온 책" }

    card = Nokogiri::HTML(response.body).at_css("main article")
    expect(card.at_css("a")["href"]).to start_with(book_path(book))
    expect(card.at_css("form input[type='submit']")["value"]).to eq(I18n.t("book_search.actions.add_to_shelf"))
    token = card.at_css("input[name='search_result_token']")["value"]

    expect {
      post bookshelf_entries_path, params: { search_result_token: token, bookshelf_entry_source: "book_search" }
    }.not_to change(Book, :count)

    expect(response).to redirect_to(book_path(book))
    expect(user.bookshelf_entries.exists?(book:)).to be(true)
    expect(other_entry.reload).to have_attributes(user_id: other_user.id, book_id: book.id)
  end

  it "shows a next link when another search results page exists" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "책", page: 1).and_return(
      {
        results: [
          {
            title: "다음 페이지 책",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "123",
            contents_excerpt: "소개",
            url: "https://example.com"
          }
        ],
        meta: { total_count: 11, pageable_count: 11, is_end: false }
      }
    )

    get book_search_path, params: { query: "책" }

    expect(response.body).to include(I18n.t("book_search.pagination.next"))
    expect(response.body).to include("query=%EC%B1%85")
    expect(response.body).to include("page=2")
  end

  it "shows a previous link on later search results pages" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "책", page: 2).and_return(
      {
        results: [
          {
            title: "이전 페이지 책",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "123",
            contents_excerpt: "소개",
            url: "https://example.com"
          }
        ],
        meta: { total_count: 11, pageable_count: 11, is_end: true }
      }
    )

    get book_search_path, params: { query: "책", page: 2 }

    expect(response.body).to include(I18n.t("book_search.pagination.previous"))
    expect(response.body).to include("page=1")
    expect(response.body).not_to include(I18n.t("book_search.pagination.next"))
  end

  it "normalizes invalid page values to page 1" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "책", page: 1).and_return(
      {
        results: [
          {
            title: "보정된 페이지 책",
            authors_text: "저자",
            publisher: "출판사",
            thumbnail: nil,
            isbn: "123",
            contents_excerpt: "소개",
            url: "https://example.com"
          }
        ],
        meta: { total_count: 1, pageable_count: 1, is_end: true }
      }
    )

    get book_search_path, params: { query: "책", page: "wrong" }

    expect(response.body).to include(I18n.t("book_search.pagination.page", page: 1))
  end

  it "shows an empty state when no results are returned" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "없는책", page: 1).and_return(
      { results: [], meta: { total_count: 0, pageable_count: 0, is_end: true } }
    )

    get book_search_path, params: { query: "없는책" }

    expect(response.body).to include("검색 결과가 없습니다")
  end

  it "shows a safe error message when book search fails" do
    sign_in user
    allow(BookSearches::SearchService).to receive(:call).with(query: "실패", page: 1).and_raise(BookSearches::KakaoAdapter::Error)

    get book_search_path, params: { query: "실패" }

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main [role='status']").text).to eq(I18n.t("search_ui.external_unavailable"))
    expect(page.text.scan(I18n.t("search_ui.external_unavailable")).size).to eq(1)
    expect(page.at_css("#flash-messages").text.strip).to be_empty
    expect(page.text).not_to include(I18n.t("book_search.errors.generic"), I18n.t("book_search.empty.title"))
    expect(page.at_css("main form input[name='query']")["value"]).to eq("실패")
  end

  it "keeps local results and pagination when external count metadata is malformed" do
    11.times { |index| Book.create!(title: "Local result #{index.to_s.rjust(2, '0')}") }
    sign_in user
    allow(BookSearches::KakaoAdapter).to receive(:search).and_return(
      "meta" => { "total_count" => [], "is_end" => true },
      "documents" => [ { "title" => "External result" } ]
    )

    get book_search_path, params: { query: "Local result" }

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main [role='status']").text).to eq(I18n.t("search_ui.external_unavailable"))
    expect(page.css("main article h3").map(&:text)).to eq(10.times.map { |index| "Local result 0#{index}" })
    expect(page.text).to include(I18n.t("book_search.pagination.next"))
  end
end
