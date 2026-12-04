require "rails_helper"

RSpec.describe "Standalone book search", type: :request do
  let(:user) { User.create!(name: "Search reader", email: "standalone-reader@example.com", password: "password123!") }
  let(:group) { Group.create!(name: "Search club", group_admin: user, group_type: :private_group, lifecycle_status: :active) }

  before { sign_in user }

  it "offers one global input-only search dialog with a validated origin and no posting group" do
    shelf = user.bookshelves.create!(name: "Search source", visibility: :private)
    origins = [ root_path, user_library_path(user, bookshelf_id: shelf.id, sort: "title"), group_path(group),
                book_search_path(group_id: group.id, search_origin: group_path(group)) ]

    origins.each do |origin|
      get origin
      page = Nokogiri::HTML(response.body)
      expect(page.css("#global-book-search-dialog").size).to eq(1)
      expect(page.at_css("header button[aria-controls='global-book-search-dialog']").text).to eq(I18n.t("book_search.nav"))
      dialog = page.at_css("#global-book-search-dialog")
      expect(dialog["open"]).to be_nil
      expect(dialog.at_css("h2").text).to eq(I18n.t("book_search.title"))
      form = dialog.at_css("form")
      expect(form["action"]).to eq(book_search_path)
      expect(form["method"]).to eq("get")
      expect(form.at_css("input[name='query']")["autofocus"]).to be_present
      expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("book_search.form.submit"))
      expect(form.css("input[name='group_id'], input[name='page']")).to be_empty
      expected_origin = origin == origins.last ? group_path(group) : origin
      expect(form.at_css("input[name='search_origin']")["value"]).to eq(expected_origin)
      expect(dialog.css("article, turbo-frame")).to be_empty
      expect(dialog.text).not_to include(I18n.t("book_search.modal.group_destination", group_name: group.name))
      expect(page.css("#global-book-search-query").size).to eq(1)
    end
  end

  it "uses Find books labels while keeping the normal search title, description and input" do
    { ko: "책 찾기", en: "Find books" }.each do |locale, label|
      I18n.with_locale(locale) do
        get book_search_path
        page = Nokogiri::HTML(response.body)
        expect(page.at_css("header button[aria-controls='global-book-search-dialog']").text).to eq(label)
        expect(page.at_css("#global-book-search-title").text).to eq(label)
        expect(page.at_css("main h1").text).to eq(label)
        expect(page.at_css("main").text).to include(I18n.t("book_search.description"))
        expect(page.at_css("main form input[name='query']")).to be_present
        expect(page.at_css("main form input[type='submit']")["value"]).to eq(label)
        expect(page.at_css("#global-book-search-dialog input[type='submit']")["value"]).to eq(label)
      end
    end
  end

  it "uses the same responsive large covers for normal search, attachment search and book headers" do
    book = Book.create!(title: "Shared large cover")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    [ "https://example.com/shared-large-cover.jpg", nil ].each do |thumbnail|
      book.update!(thumbnail:)
      size_classes = thumbnail ? %w[max-h-36 max-w-24 md:max-h-56 md:max-w-40] : %w[h-36 w-24 md:h-56 md:w-40]

      get book_path(book)
      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      header_cover = thumbnail ? header.at_css("img[src='#{thumbnail}']") : header.at_css("div.h-36.w-24")
      expect(header_cover["class"].split).to include(*size_classes)

      [ {}, { attachment: 1 } ].each do |context|
        get book_search_path, params: context.merge(query: book.title)
        result = Nokogiri::HTML(response.body).at_css("main article")
        result_cover = thumbnail ? result.at_css("img[src='#{thumbnail}']") : result.at_css("div.h-36.w-24")
        expect(result_cover["class"].split).to include(*size_classes)
        expect(result.text).to include(book.title)
        expect(result_cover["class"].split).to include("h-auto", "w-auto", "object-contain") if thumbnail
      end
    end
  end

  it "keeps ISBN out of both result cards and places each mode's buttons in the bottom action area" do
    book = Book.create!(title: "Shared result card", authors_text: "Card author", publisher: "Card publisher", isbn: "9780140328721")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    [ {}, { attachment: 1 } ].each do |context|
      get book_search_path, params: context.merge(query: book.title)
      card = Nokogiri::HTML(response.body).at_css("main article")
      actions = card.at_css("[data-field='actions']")
      expect(card.text).to include(book.title, book.authors_text, book.publisher)
      expect(card.text).not_to include(I18n.t("books.show.isbn"), book.isbn)
      expect(actions.parent.at_css("h3").text).to eq(book.title)
      expect(actions.parent.element_children.last).to eq(actions)

      if context[:attachment]
        form = actions.at_css("form[data-book-selection-form='add']")
        expect(form["action"]).to eq(jjaek_books_path)
        expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("jjaek_books.choose"))
        expect(form.at_css("input[name='book_id']")["value"]).to eq(book.id.to_s)
        expect(card["data-isbn"]).to eq(book.canonical_isbn)
        expect(actions.css("a")).to be_empty
      else
        expect(actions.at_css("a").text).to eq(I18n.t("book_search.actions.open_internal"))
        expect(actions.at_css("form")["action"]).to eq(bookshelf_entries_path)
      end
    end
  end

  it "opens the shared search dialog from the library while keeping its validated origin" do
    shelf = user.bookshelves.create!(name: "Search source", visibility: :private)
    origin = user_library_path(user, bookshelf_id: shelf.id, sort: "title")
    get origin
    page = Nokogiri::HTML(response.body)
    button = page.at_css("main button[aria-controls='global-book-search-dialog']")
    expect(button.text).to eq(I18n.t("book_search.nav"))
    expect(button["data-action"]).to eq("book-modal#open")
    expect(page.at_css("body")["data-controller"]).to eq("book-modal")
    expect(page.at_css("header")["data-controller"]).to eq("mobile-navigation")
    expect(page.css("#global-book-search-dialog").size).to eq(1)
    expect(page.css("main a[href^='#{book_search_path}']")).to be_empty
    form = page.at_css("#global-book-search-dialog form")
    expect(form["action"]).to eq(book_search_path)
    expect(form["method"]).to eq("get")
    expect(form.at_css("input[name='search_origin']")["value"]).to eq(origin)
    expect(form.at_css("input[name='group_id']")).to be_nil

    get form["action"], params: { query: "", search_origin: origin }
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(origin)
  end

  it "uses the shared attachment picker with the club destination and validated origin" do
    get group_path(group)
    page = Nokogiri::HTML(response.body)
    composer = page.at_css("#jjaek-composer")
    expect(composer["data-group-id"]).to eq(group.id.to_s)
    expect(composer["data-selection-url"]).to eq(jjaek_books_path)
    expect(composer.at_css("#jjaek-publish-form")["action"]).to eq(group_jjaeks_path(group))
    expect(composer.at_css("button[data-book-selection-open]")["aria-controls"]).to eq("book-selection-window")
    expect(page.css("#group-book-search-dialog")).to be_empty
    window = page.at_css("#book-selection-window")
    expect(window["hidden"]).to be_present
    expect(window["data-book-selection-max-books-value"]).to eq("5")
    expect(page.at_css("#global-book-search-dialog input[name='group_id']")).to be_nil
    expect(page.at_css("#global-book-search-dialog").text).not_to include(
      I18n.t("book_search.modal.group_destination", group_name: group.name)
    )

    get jjaek_books_path, params: { group_id: group.id, search_origin: group_path(group) }
    expect(response).to have_http_status(:ok)
    panel = Nokogiri::HTML(response.body)
    form = panel.at_css("form[data-book-selection-form='search']")
    expect(form["action"]).to eq(book_search_path)
    expect(form["method"]).to eq("get")
    expect(form["data-turbo-frame"]).to eq("_top")
    expect(form.at_css("input[name='query']")).to be_present
    expect(form.at_css("input[name='attachment']")["value"]).to eq("1")
    expect(form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
    expect(form.at_css("input[name='search_origin']")["value"]).to eq(group_path(group))
    expect(panel.at_css("button[aria-controls='book-selection-selected-books']")["aria-expanded"]).to eq("false")
    expect(panel.at_css("#book-selection-selected-count").text).to eq(I18n.t("jjaek_books.selected_count", count: 0, max: 5))
    expect(panel.css("textarea[name='jjaek[content]'], article")).to be_empty

    get form["action"], params: { attachment: "1", group_id: group.id, search_origin: group_path(group) }
    expect(response).to have_http_status(:ok)
    results = Nokogiri::HTML(response.body)
    expect(results.at_css("main h1")).to be_nil
    expect(results.at_css("main").text).not_to include(I18n.t("book_search.description"))
    expect(results.at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    expect(results.at_css("#book-selection-search-results")).to be_present
    expect(results.at_css("[data-book-selection-page] #book-selection-search-results")).to be_present
    expect(results.at_css("#jjaek-composer[data-turbo-permanent]")).to be_present
    expect(results.at_css("main form[action='#{book_search_path}']")).to be_nil
  end

  it "uses the club origin only for returning when a global search selects a shelved book" do
    book = Book.create!(title: "Global club search book")
    user.bookshelf_entries.create!(book: book)
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    get book_search_path, params: { query: "Global club", search_origin: group_path(group) }

    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main input[name='group_id']")).to be_nil
    expect(page.at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    link = page.at_css("main article a")
    results_path = book_search_path(query: "Global club", page: 1, search_origin: group_path(group))
    expect(link["href"]).to eq(book_path(book, return_to: results_path))
    get link["href"]
    form = Nokogiri::HTML(response.body).at_css("#book-jjaek-form form")
    expect(form["action"]).to eq(jjaeks_path)
    expect(Nokogiri::HTML(response.body).at_css("input[name='selected_books[]'][value='#{book.id}'][form='jjaek-publish-form']")).to be_present
    expect(form.at_css("select[name='jjaek[group_id]']")).to be_nil
  end

  it "shows the search form without requesting results when the query is absent" do
    expect(BookSearches::SearchService).not_to receive(:call)
    get book_search_path, params: { group_id: group.id, search_origin: group_path(group) }

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    form = page.at_css("main form")
    expect(form["action"]).to eq(book_search_path)
    expect(form["method"]).to eq("get")
    expect(form.at_css("input[name='query']")).to be_present
    expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("book_search.form.submit"))
    expect(form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
    expect(form.at_css("input[name='search_origin']")["value"]).to eq(group_path(group))
    expect(form.ancestors("noscript, dialog, turbo-frame")).to be_empty
    expect(page.css("main article")).to be_empty
    expect(page.text).not_to include(I18n.t("book_search.empty.title"))
  end

  it "keeps input and results together and restarts a changed query on page one" do
    Book.create!(title: "Replacement search result")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    get book_search_path, params: { query: "Previous", page: 2, group_id: group.id, search_origin: group_path(group) }

    form = Nokogiri::HTML(response.body).at_css("main form")
    expect(form.at_css("input[name='query']")["value"]).to eq("Previous")
    expect(form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
    expect(form.at_css("input[name='search_origin']")["value"]).to eq(group_path(group))
    expect(form.css("input[name='page'], input[name='modal'], input[name='return_to']")).to be_empty
    get form["action"], params: { query: "Replacement", group_id: group.id, search_origin: group_path(group) }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main input[name='query']")["value"]).to eq("Replacement")
    expect(page.at_css("main article").text).to include("Replacement search result")
    expect(page.text).to include(I18n.t("book_search.pagination.page", page: 1))
    expect(page.at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    expect(response.body).to include("<!DOCTYPE html>")
  end

  it "falls back to the club or own library without a valid origin" do
    other = User.create!(name: "Other", email: "search-other@example.com", password: "password123!")
    private_group = Group.create!(name: "Inaccessible", group_admin: other, group_type: :private_group, lifecycle_status: :active)
    [ nil, "https://example.com", "//example.com", "/users/sign_out", group_path(private_group), [ root_path ] ].each do |origin|
      get book_search_path, params: { search_origin: origin }
      expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(user_library_path(user))

      get book_search_path, params: { group_id: group.id, search_origin: origin }
      expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    end
  end

  it "keeps the search result return path after a Turbo card replacement" do
    book = Book.create!(title: "Turbo search book")
    search_path = book_search_path(query: "Turbo", page: 2, group_id: group.id, search_origin: group_path(group))

    post bookshelf_entries_path, params: {
      book_id: book.id, group_id: group.id, bookshelf_entry_source: "book_search", return_to: search_path
    }, headers: { "ACCEPT" => "text/vnd.turbo-stream.html" }

    page = Nokogiri::HTML(response.body)
    stream = page.at_css('turbo-stream[action="replace"]')
    expect(stream["target"]).to eq("book_search_result_stored_#{book.id}")
    link = stream.at_css("template article a")
    expect(link["href"]).to eq(book_path(book, group_id: group.id, return_to: search_path))
    expect(stream.text).to include(I18n.t("book_search.actions.in_shelf"))
    get link["href"]
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(search_path)
  end

  it "renders a full search page with group context without creating books" do
    book = Book.create!(title: "Local book")
    allow(BookSearches::SearchService).to receive(:call).and_raise(BookSearches::KakaoAdapter::Error)

    expect {
      get book_search_path, params: { query: "Local", group_id: group.id }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="group_id"]')["value"]).to eq(group.id.to_s)
    book_link = page.css("a").find do |link|
      URI.parse(link["href"]).path == book_path(book)
    end
    expect(book_link).to be_present
    link_params = Rack::Utils.parse_query(URI.parse(book_link["href"]).query)
    expect(link_params["group_id"]).to eq(group.id.to_s)
    return_uri = URI.parse(link_params.fetch("return_to"))
    expect(return_uri.path).to eq(book_search_path)
    expect(Rack::Utils.parse_query(return_uri.query)).to include(
      "group_id" => group.id.to_s, "page" => "1", "query" => "Local"
    )
    expect(page.text).to include(I18n.t("search_ui.external_unavailable"), group.name, I18n.t("books.thumbnail.no_thumbnail"))
    expect(response.body).to include("<!DOCTYPE html>")
    expect(page.css("#flash-messages [role='alert']")).to be_empty
    expect(page.at_css("main [role='status']").text).to eq(I18n.t("search_ui.external_unavailable"))
    expect(page.text.scan(I18n.t("search_ui.external_unavailable")).size).to eq(1)
    expect(page.text).not_to include(I18n.t("book_search.errors.generic"))

    get book_search_path, params: { attachment: 1, query: "Local", group_id: group.id, selected_books: [ book.id ] }
    page = Nokogiri::HTML(response.body)
    expect(page.css("#flash-messages [role='alert']")).to be_empty
    expect(page.at_css("#book-selection-search-results [role='status']").text).to eq(I18n.t("search_ui.external_unavailable"))
    expect(page.text.scan(I18n.t("search_ui.external_unavailable")).size).to eq(1)
    expect(page.at_css("[data-book-id='#{book.id}'] [data-book-selection-selected]")["hidden"]).to be_nil
  end

  it "searches existing authors and publishers and escapes SQL wildcard characters" do
    author_match = Book.create!(title: "One", authors_text: "Literal%Author")
    publisher_match = Book.create!(title: "Two", publisher: "Literal%Press")
    excluded = Book.create!(title: "Wrong", authors_text: "Literal unrelated")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    get book_search_path, params: { query: "Literal%" }

    expect(response.body).to include(author_match.title, publisher_match.title)
    expect(response.body).not_to include(excluded.title)
  end

  it "keeps distinct cards and existing-book links for DB books with identical titles" do
    books = 2.times.map { Book.create!(title: "Same local title") }
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    get book_search_path, params: { query: "Same local" }
    cards = Nokogiri::HTML(response.body).css("article")
    expect(cards.map { |card| card["id"] }.uniq.size).to eq(2)
    links = cards.map { |card| URI.parse(card.at_css("a")["href"]) }
    expect(links.map(&:path)).to eq(books.map { |book| book_path(book) })
    links.each do |link|
      return_to = Rack::Utils.parse_query(link.query).fetch("return_to")
      return_uri = URI.parse(return_to)
      expect(return_uri.path).to eq(book_search_path)
      expect(Rack::Utils.parse_query(return_uri.query)).to include(
        "page" => "1", "query" => "Same local"
      )
    end
  end

  it "uses signed previews for partial external results without inventing a book id" do
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "Partial book", url: "https://example.com/partial" } ], meta: { pageable_count: 1, is_end: true }
    )
    expect {
      get book_search_path, params: { query: "Partial", page: 2, group_id: group.id, search_origin: group_path(group) }
    }.not_to change(Book, :count)
    page = Nokogiri::HTML(response.body)
    link = page.at_css('a[href^="/books/lookup"]')
    expect(link).to be_present
    expect(page.at_css('input[name="book_id"]')).to be_nil
    token = page.at_css('input[name="search_result_token"]')["value"]
    expect(BookSearches::ResultToken.verify(token, user: user)[:title]).to eq("Partial book")
    expect { get link["href"] }.not_to change(Book, :count)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("bookshelf_entries.new.title"))
    preview = Nokogiri::HTML(response.body)
    search_path = book_search_path(query: "Partial", page: 2, group_id: group.id, search_origin: group_path(group))
    expect(preview.at_css("a[data-back-link]")["href"]).to eq(search_path)
    return_to = preview.at_css('input[name="return_to"]')["value"]
    expect(return_to).to eq(search_path)
    expect {
      post bookshelf_entries_path, params: { search_result_token: token, group_id: group.id, return_to: return_to }
    }.to change(Book, :count).by(1).and change(BookshelfEntry, :count).by(1)
    expect(response).to redirect_to(book_path(Book.last, group_id: group.id, return_to: search_path))
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(search_path)
    expect {
      post bookshelf_entries_path, params: { search_result_token: token, group_id: group.id, return_to: return_to }
    }.not_to change { [ Book.count, BookshelfEntry.count ] }
  end

  it "reuses existing DB books and keeps group context on registration" do
    book = Book.create!(title: "Stored book", description: "Original metadata")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    get book_search_path, params: { query: "Stored", group_id: group.id, search_origin: group_path(group) }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="book_id"]')["value"]).to eq(book.id.to_s)
    search_path = page.at_css('input[name="return_to"]')["value"]
    expect(search_path).to eq(book_search_path(query: "Stored", page: 1, group_id: group.id, search_origin: group_path(group)))
    expect {
      post bookshelf_entries_path, params: { book_id: book.id, group_id: group.id, return_to: search_path }
    }.not_to change(Book, :count)
    expect(response).to redirect_to(book_path(book, group_id: group.id, return_to: search_path))
    expect(book.reload.description).to eq("Original metadata")
  end

  it "keeps pagination and group context when DB results continue and the external service fails" do
    11.times { |index| Book.create!(title: "Paged local #{index}") }
    allow(BookSearches::SearchService).to receive(:call).and_raise(BookSearches::KakaoAdapter::Error)
    get book_search_path, params: { query: "Paged", group_id: group.id, search_origin: group_path(group) }
    page = Nokogiri::HTML(response.body)
    expect(page.css("article").size).to eq(10)
    next_link = page.css("a").find { |link| link.text == I18n.t("book_search.pagination.next") }
    expect(next_link).to be_present
    expect(Rack::Utils.parse_query(URI.parse(next_link["href"]).query)).to include(
      "query" => "Paged", "page" => "2", "group_id" => group.id.to_s, "search_origin" => group_path(group)
    )
    get next_link["href"]
    page = Nokogiri::HTML(response.body)
    expect(page.css("article").size).to eq(1)
    expect(response.body).to include('name="group_id"')
    expect(page.at_css('main input[name="query"]')["value"]).to eq("Paged")
    expect(page.at_css('main input[name="search_origin"]')["value"]).to eq(group_path(group))
    expect(page.at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    search_path = book_search_path(query: "Paged", page: 2, group_id: group.id, search_origin: group_path(group))
    get page.at_css("article a")["href"]
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(search_path)
    get search_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[data-back-link]")["href"]).to eq(group_path(group))
    previous_link = page.css("a").find { |link| link.text == I18n.t("book_search.pagination.previous") }
    get previous_link["href"]
    expect(Nokogiri::HTML(response.body).css("article").size).to eq(10)
  end

  it "rejects search in an inaccessible group" do
    outsider = User.create!(name: "Outsider", email: "standalone-outsider@example.com", password: "password123!")
    group
    sign_in outsider
    get book_search_path, params: { group_id: group.id }
    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include(group.name)
  end

  describe "shelf registration from attachment search" do
    [ :stored, :external ].each do |source|
      it "registers a #{source} result independently and replaces only its shelf controls" do
        selected_book = Book.create!(title: "Already selected")
        attributes = { title: "Attachment shelf result", isbn: "9780140328721", url: "https://example.com/attachment-shelf" }
        if source == :stored
          book = Book.create!(title: attributes[:title])
          shelf = user.default_bookshelf
          results = []
          search_page = 1
        else
          shelf = user.bookshelves.create!(name: "Chosen private shelf", visibility: :private)
          results = [ attributes ]
          search_page = 2
        end
        allow(BookSearches::SearchService).to receive(:call).and_return(results: results, meta: { is_end: true })
        search_params = { attachment: 1, query: attributes[:title], page: search_page,
                          selected_books: [ selected_book.id ], search_origin: root_path }

        get book_search_path, params: search_params
        card = Nokogiri::HTML(response.body).at_css("[data-book-selection-result]")
        selection_form = card.at_css("form[data-book-selection-form='add']")
        shelf_form = card.at_css("form[action='#{bookshelf_entries_path}']")
        target = shelf_form.ancestors("[id]").find { |node| node["id"].start_with?("attachment_search_shelf_") }["id"]
        expect(shelf_form.ancestors("form")).to be_empty
        expect(shelf_form).not_to eq(selection_form)
        expect(shelf_form["data-book-selection-form"]).to be_nil
        expect(selection_form.at_css("input[name='selected_books[]'][value='#{selected_book.id}']")).to be_present
        expect(card.at_css("dialog").present?).to eq(source == :external)

        params = shelf_form.css("input[type='hidden'][name]").to_h { |input| [ input["name"], input["value"] ] }
        if source == :stored
          expect(params["book_id"]).to eq(book.id.to_s)
        else
          expect(BookSearches::ResultToken.verify(params["search_result_token"], user: user)[:title]).to eq(attributes[:title])
          expect(shelf_form.at_css("input[type='radio'][checked]")["value"]).to eq(user.default_bookshelf.id.to_s)
          dialog = card.at_css("dialog")
          error_target = Rails.application.message_verifier("shelf_error_target").verified(
            params["shelf_error_target"], purpose: "user:#{user.id}:jjaek_attachment_search"
          )
          expect(error_target).to eq("#{dialog['id']}_error")
          expect(dialog.at_css("[id='#{error_target}']")).to be_present
          params[:bookshelf_entry] = { bookshelf_id: shelf.id }
        end
        expect {
          post shelf_form["action"], params: params, headers: { "Accept" => "text/vnd.turbo-stream.html" }
        }.to change(BookshelfEntry, :count).by(1).and change(BookActivity, :count).by(1)

        expect(response).to have_http_status(:ok)
        entry = user.bookshelf_entries.order(:id).last
        expect(entry.bookshelf).to eq(shelf)
        expect(Jjaek.count).to eq(0)
        expect(JjaekBookAttachment.count).to eq(0)
        streams = Nokogiri::HTML(response.body).css("turbo-stream")
        expect(streams.map { |stream| stream["target"] }).to contain_exactly(target, "flash-messages")
        expect(streams.find { |stream| stream["target"] == target }.at_css("template > div")["id"]).to eq(target)
        shelf_label = shelf.is_default? ? I18n.t("book_search.actions.in_shelf") : I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name)
        expect(response.body).to include(shelf_label)

        other_shelf = source == :stored ? user.bookshelves.create!(name: "Other shelf") : user.default_bookshelf
        params[:bookshelf_entry] = { bookshelf_id: other_shelf.id }
        expect {
          post shelf_form["action"], params: params, headers: { "Accept" => "text/vnd.turbo-stream.html" }
        }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count ] }
        expect(entry.reload.bookshelf).to eq(shelf)

        get book_search_path, params: search_params
        card = Nokogiri::HTML(response.body).at_css("[data-book-selection-result]")
        expect(card.at_css("[id^='attachment_search_shelf_'] button[disabled]").text.strip).to eq(shelf_label)
        expect(card.css("form[action='#{bookshelf_entries_path}']")).to be_empty
        expect(card.at_css("form[data-book-selection-form='add'] input[name='selected_books[]'][value='#{selected_book.id}']")).to be_present
      end
    end

    it "keeps registration available at the attachment limit and preserves an already selected result" do
      books = 5.times.map { |index| Book.create!(title: "Limit selection #{index}") }
      candidate = Book.create!(title: "Limit candidate")
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

      get book_search_path, params: { attachment: 1, query: "Limit", selected_books: books.map(&:id) }
      page = Nokogiri::HTML(response.body)
      selected = page.at_css("[data-book-id='#{books.first.id}']")
      expect(selected.at_css("[data-book-selection-selected]")["hidden"]).to be_nil
      candidate_card = page.at_css("[data-book-id='#{candidate.id}']")
      expect(candidate_card.at_css("[data-book-selection-add] input[type='submit']")["disabled"]).to be_present
      expect(candidate_card.at_css("form[action='#{bookshelf_entries_path}'] input[type='submit']")["disabled"]).to be_nil
    end

    it "updates only the modal error for invalid tokens without setting a page flash" do
      book = Book.create!(title: "Modal error target")
      user.bookshelves.create!(name: "Modal target shelf", visibility: :private)
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
      pages = {
        "book_search" => book_search_path(query: book.title),
        "jjaek_attachment" => new_jjaek_path(selected_books: [ book.id ]),
        "jjaek_attachment_search" => book_search_path(attachment: 1, query: book.title)
      }
      pages.each do |source, path|
        get path
        form = Nokogiri::HTML(response.body).at_css("form input[name='bookshelf_entry_source'][value='#{source}']").parent
        target = "#{form.ancestors('dialog').first['id']}_error"
        signed_target = form.at_css("input[name='shelf_error_target']")["value"]
        expect {
          post bookshelf_entries_path,
               params: { bookshelf_entry_source: source, search_result_token: "invalid", shelf_error_target: signed_target },
               headers: { "Accept" => "text/vnd.turbo-stream.html" }
        }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count, Jjaek.count, JjaekBookAttachment.count ] }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.media_type).to eq("text/vnd.turbo-stream.html")
        streams = Nokogiri::HTML(response.body).css("turbo-stream")
        expect(streams.map { |stream| [ stream["action"], stream["target"] ] }).to eq([ [ "update", target ] ])
        expect(streams.first.at_css("template [role='alert']").text).to eq(I18n.t("book_search.errors.invalid_result"))
        expect(flash[:alert]).to be_nil
      end
    end

    it "rejects arbitrary modal targets and targets signed for a different registration source" do
      book = Book.create!(title: "Protected modal target")
      user.bookshelves.create!(name: "Protected target shelf", visibility: :private)
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
      get book_search_path(query: book.title)
      signed_target = Nokogiri::HTML(response.body).at_css("input[name='shelf_error_target']")["value"]

      %w[book_search jjaek_attachment_search].each do |source|
        targets = [ "flash-messages", "jjaek-publish-form", "attachment_search_book_search_result_stored_#{book.id}_shelf_dialog_error" ]
        targets << signed_target if source == "jjaek_attachment_search"
        targets.each do |target|
          expect {
            post bookshelf_entries_path,
                 params: { bookshelf_entry_source: source, search_result_token: "invalid", shelf_error_target: target },
                 headers: { "Accept" => "text/vnd.turbo-stream.html" }
          }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count, Jjaek.count, JjaekBookAttachment.count ] }

          if source == "book_search"
            expect(response).to redirect_to(book_search_path)
            expect(response.body).not_to include("<turbo-stream")
          else
            expect(response).to have_http_status(:unprocessable_content)
            streams = Nokogiri::HTML(response.body).css("turbo-stream")
            expect(streams.map { |stream| stream["target"] }).to eq([ "flash-messages" ])
            expect(streams.first.css("template [role='alert']").size).to eq(1)
            expect(streams.first.at_css("template [role='alert']").text.strip).to eq(I18n.t("book_search.errors.invalid_result"))
          end
          expect(flash[:alert]).to eq(I18n.t("book_search.errors.invalid_result"))
        end
      end
    end

    it "returns only a flash Stream for invalid tokens or another user's target shelf outside a modal" do
      book = Book.create!(title: "Registration failure")
      outsider = User.create!(name: "Shelf owner", email: "attachment-shelf-owner@example.com", password: "password123!")
      foreign_shelf = outsider.bookshelves.create!(name: "Other user's private shelf", visibility: :private)
      foreign_token = BookSearches::ResultToken.issue({ title: "Foreign token", url: "https://example.com/foreign-shelf" }, user: outsider)
      invalid_requests = [
        { search_result_token: "invalid" },
        { search_result_token: foreign_token },
        { book_id: book.id, bookshelf_entry: { bookshelf_id: foreign_shelf.id } }
      ]

      invalid_requests.each do |params|
        expect {
          post bookshelf_entries_path, params: params.merge(bookshelf_entry_source: "jjaek_attachment_search"),
               headers: { "Accept" => "text/vnd.turbo-stream.html" }
        }.not_to change { [ Book.count, BookshelfEntry.count, BookActivity.count, Jjaek.count, JjaekBookAttachment.count ] }
        expect(response).not_to be_redirect
        expect(response).not_to have_http_status(:ok)
        expect(response.media_type).to eq("text/vnd.turbo-stream.html")
        streams = Nokogiri::HTML(response.body).css("turbo-stream")
        expect(streams.map { |stream| stream["target"] }).to eq([ "flash-messages" ])
        expect(response.body).not_to include(foreign_shelf.name)
      end
    end
  end
end
