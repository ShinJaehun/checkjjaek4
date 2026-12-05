require "rails_helper"

RSpec.describe "Standalone book search", type: :system do
  include Warden::Test::Helpers

  let(:user) { User.create!(name: "Search reader", email: "search-system@example.com", password: "password123!") }
  let!(:group) { Group.create!(name: "Search club", group_admin: user, group_type: :private_group, lifecycle_status: :active) }

  before do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 900 ]
    login_as user, scope: :user
  end

  after { Warden.test_reset! }

  def open_global_search
    within("header[data-controller='mobile-navigation']") do
      expect(page).to have_button(I18n.t("book_search.nav"), count: 1, visible: true, enable_aria_label: true)
      click_button I18n.t("book_search.nav"), enable_aria_label: true
    end

    expect(page).to have_css("#global-book-search-dialog[open]")
    expect(page).to have_css("#global-book-search-query:focus")
  end

  def submit_global_search
    within("#global-book-search-dialog") do
      click_button I18n.t("book_search.form.submit")
    end
  end

  def open_attachment_search
    within("#jjaek-composer") { click_button I18n.t("jjaek_books.add") }
    expect(page).to have_current_path(group_path(group))
    if page.evaluate_script("window.matchMedia('(width < 40rem)').matches")
      expect(page).to have_css("#global-book-search-dialog[open] #global-book-search-query:focus")
      expect(page).to have_css("#book-selection-window[hidden]", visible: :all)
    else
      expect(page).to have_css("#book-selection-window #book-selection-query")
    end
    expect(page).to have_css("#jjaek-composer[data-group-id='#{group.id}'] form[action='#{group_jjaeks_path(group)}']", visible: :all)
  end

  def search_attachments(query)
    initial_search = page.has_css?("#global-book-search-dialog[open]", wait: 0)
    within(initial_search ? "#global-book-search-dialog" : "#book-selection-window") do
      fill_in(initial_search ? "global-book-search-query" : "book-selection-query", with: query)
      click_button I18n.t("book_search.form.submit")
    end
  end

  def expect_attachment_search(query:, page_number: 1, book_ids: [])
    expect(page).to have_current_path(book_search_path, ignore_query: true)
    expect(page).to have_css("#book-selection-search-results [data-book-selection-results-state][data-query='#{query}'][data-page='#{page_number}']", visible: :all)
    expect(page).to have_field("book-selection-query", with: query)
    parameters = Rack::Utils.parse_nested_query(URI.parse(page.current_url).query)
    expect(parameters).to include("attachment" => "1", "group_id" => group.id.to_s,
                                  "query" => query, "search_origin" => group_path(group))
    expect(parameters.fetch("page", "1")).to eq(page_number.to_s)
    expect(parameters.fetch("selected_books").reject(&:empty?)).to eq(book_ids.map(&:to_s))
  end

  def open_book_composer
    expect(page).to have_css("#book-jjaeks-tab[aria-selected='true']")
    expect(page).to have_no_css("#book-jjaek-form")
    find("button[aria-controls='book-jjaek-form'][aria-expanded='false']").click
  end

  def expect_composer(book:, group_context: nil)
    expect(page).to have_no_css("#jjaek-composer[data-turbo-permanent]", visible: :all)
    destination = group_context ? group_jjaeks_path(group_context) : jjaeks_path
    expect(page).to have_css("#jjaek-publish-form[action='#{destination}'] textarea[name='jjaek[content]']")
    expect(page).to have_css("#jjaek-attached-books input[name='selected_books[]'][value='#{book.id}'][form='jjaek-publish-form']", visible: :all)
    expect(page).to have_css("#jjaek-attached-books [data-book-key='#{book.id}']", text: book.title)
    if group_context
      expect(page).to have_css("#jjaek-composer[data-group-id='#{group_context.id}']")
      expect(page).to have_no_css("#jjaek-publish-form [name='jjaek[visibility]']", visible: :all)
    else
      expect(page).to have_checked_field(I18n.t("jjaeks.visibility.public_jjaek"), visible: :all)
    end
  end

  def expect_search_path(query:, page_number: nil, group_id: group.id)
    expected_query = {
      "query" => query,
      "search_origin" => group_path(group)
    }
    expected_query["group_id"] = group_id.to_s if group_id
    expected_query["page"] = page_number.to_s if page_number

    expected_query.each do |key, value|
      parameter = "#{key}=#{Rack::Utils.escape(value)}"
      expect(page).to have_current_path(
        %r{\A#{Regexp.escape(book_search_path)}\?(?:[^&]*&)*#{Regexp.escape(parameter)}(?:&|\z)}
      )
    end
    expect(Rack::Utils.parse_query(URI.parse(page.current_url).query)).to eq(expected_query)
  end

  def expect_search_url(expected_path)
    expected_uri = URI.parse(expected_path)
    expect(page).to have_current_path(expected_uri.path, ignore_query: true)
    expect(Rack::Utils.parse_query(URI.parse(page.current_url).query)).to eq(
      Rack::Utils.parse_query(expected_uri.query)
    )
  end

  it "searches globally and writes a personal Jjaek with the selected book on the common form" do
    book = Book.create!(title: "Personal search book")
    user.bookshelf_entries.create!(book: book)
    counts = [ Book.count, BookshelfEntry.count ]
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    visit root_path
    open_global_search
    expect(page).to have_current_path(root_path)
    expect(page).to have_field(I18n.t("book_search.form.query"), with: "")
    expect(page).to have_no_text(I18n.t("book_search.empty.title"))
    fill_in I18n.t("book_search.form.query"), with: "Personal search"
    submit_global_search
    expect(page).to have_current_path(book_search_path, ignore_query: true)
    expect(Rack::Utils.parse_query(URI.parse(page.current_url).query)).to eq(
      "query" => "Personal search",
      "search_origin" => root_path
    )
    expect(page).to have_no_css("#global-book-search-dialog[open]")
    expect(page).to have_text(I18n.t("book_search.actions.in_shelf"))
    expect(page).to have_no_button(I18n.t("book_search.actions.add_to_shelf"))
    click_link I18n.t("book_search.actions.open_internal")
    open_book_composer
    expect_composer(book:)
    expect([ Book.count, BookshelfEntry.count ]).to eq(counts)
    fill_in "jjaek[content]", with: "Personal search reading note"
    within("#jjaek-composer") { click_button I18n.t("jjaeks.actions.publish_short") }
    expect(page).to have_text("Personal search reading note")
    post = user.jjaeks.find_by!(content: "Personal search reading note")
    expect(post.attached_books).to eq([ book ])
    expect(post.group).to be_nil
    expect([ Book.count, BookshelfEntry.count ]).to eq(counts)
  end

  it "keeps global club searches personal through pagination, repeat searches, and return navigation" do
    11.times { |index| Book.create!(title: "Paged global #{index}") }
    book = Book.create!(title: "Replacement global book")
    user.bookshelf_entries.create!(book: book)
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    visit group_path(group)
    open_global_search
    fill_in I18n.t("book_search.form.query"), with: "Paged global"
    submit_global_search
    expect_search_path(query: "Paged global", group_id: nil)
    click_link I18n.t("book_search.pagination.next")
    expect_search_path(query: "Paged global", page_number: 2, group_id: nil)
    fill_in I18n.t("book_search.form.query"), with: "Replacement global"
    within("main") { click_button I18n.t("book_search.form.submit") }
    expect_search_path(query: "Replacement global", group_id: nil)
    click_link I18n.t("book_search.actions.open_internal")
    search_path = book_search_path(query: "Replacement global", page: 1, search_origin: group_path(group))
    expect(page).to have_current_path(book_path(book, return_to: search_path))
    open_book_composer
    expect_composer(book:)
    find("a[data-back-link]").click
    expect(page).to have_current_path(search_path)
    find("a[data-back-link]").click
    expect(page).to have_current_path(group_path(group))
  end

  [ 390, 1280 ].each do |width|
    it "reuses the global dialog from the library and returns to its shelf at #{width}px" do
      shelf = user.bookshelves.create!(name: "Library search shelf", visibility: :private)
      book = Book.create!(title: "Library modal book")
      user.bookshelf_entries.create!(book: book, bookshelf: shelf)
      origin = user_library_path(user, bookshelf_id: shelf.id, sort: "title")
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
      page.driver.browser.manage.window.resize_to(width, 900)
      visit origin

      find("main button[aria-controls='global-book-search-dialog']").click
      expect(page).to have_current_path(origin)
      expect(page).to have_css("#global-book-search-dialog", count: 1, visible: :all)
      expect(page).to have_css("#global-book-search-dialog[open]")
      expect(page).to have_css("#global-book-search-query:focus")
      if width == 390
        dialog = find("#global-book-search-dialog[open]")
        browser = page.driver.browser
        begin
          [ 320, 360, 390, 430 ].each do |mobile_width|
            browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: mobile_width, height: 900, deviceScaleFactor: 1, mobile: false)
            expect(page.evaluate_script("window.innerWidth")).to eq(mobile_width)
            expect(dialog.evaluate_script(<<~JS)).to be(true), "Close button does not fit at #{mobile_width}px"
              (() => {
                const button = this.querySelector('button[data-action="book-modal#close"]')
                const close = button.getBoundingClientRect()
                const title = this.querySelector('h2').getBoundingClientRect()
                return close.width >= 44 && close.height >= 44 && title.right <= close.left &&
                  close.right <= this.getBoundingClientRect().right
              })()
            JS
          end
        ensure
          browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
        end
      end
      within("#global-book-search-dialog") { click_button I18n.t("book_search.actions.close"), enable_aria_label: true }
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_css("main button[aria-controls='global-book-search-dialog']:focus")

      find("main button[aria-controls='global-book-search-dialog']").click
      expect(page).to have_css("#global-book-search-query:focus")
      find("#global-book-search-query").send_keys(:escape)
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_css("main button[aria-controls='global-book-search-dialog']:focus")
      expect(page).to have_no_css("body[style*='overflow: hidden']")

      open_global_search
      within("#global-book-search-dialog") { click_button I18n.t("book_search.actions.close"), enable_aria_label: true }
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      find("main button[aria-controls='global-book-search-dialog']").click
      fill_in I18n.t("book_search.form.query"), with: "Library modal"
      submit_global_search
      expect(page).to have_current_path(book_search_path, ignore_query: true)
      expect(Rack::Utils.parse_query(URI.parse(page.current_url).query)).to eq(
        "query" => "Library modal", "search_origin" => origin
      )
      page.go_back
      expect(page).to have_current_path(origin)
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_no_css("body[style*='overflow: hidden']")

      find("main button[aria-controls='global-book-search-dialog']").click
      expect(page).to have_css("#global-book-search-query:focus")
      fill_in I18n.t("book_search.form.query"), with: "Library modal"
      submit_global_search
      expect(page).to have_current_path(book_search_path, ignore_query: true)
      click_link I18n.t("book_search.actions.open_internal")
      results_path = book_search_path(query: "Library modal", page: 1, search_origin: origin)
      expect(page).to have_current_path(book_path(book, return_to: results_path))
      open_book_composer
      expect_composer(book:)
      find("a[data-back-link]").click
      expect(page).to have_current_path(results_path)
      find("a[data-back-link]").click
      expect(page).to have_current_path(origin)
    end

    it "closes and restores focus and Turbo cache correctly at #{width}px" do
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
      page.driver.browser.manage.window.resize_to(width, 900)
      visit root_path
      if width < 1024
        click_button I18n.t("navigation.menu"), enable_aria_label: true
        expect(page).to have_css("header button[data-mobile-navigation-target='button'][aria-expanded='true']")
      end
      open_global_search
      focus_selector = "header button[aria-controls='global-book-search-dialog']:focus"
      expect(page).to have_css("#global-book-search-query:focus")
      expect(page).to have_css("body[style*='overflow: hidden']")
      expect(page).to have_css("header button[data-mobile-navigation-target='button'][aria-expanded='false']", visible: :all)
      find("#global-book-search-query").send_keys(:escape)
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_no_css("body[style*='overflow: hidden']")
      expect(page).to have_css(focus_selector)

      open_global_search
      within("#global-book-search-dialog") { click_button I18n.t("book_search.actions.close"), enable_aria_label: true }
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_css(focus_selector)

      open_global_search
      fill_in I18n.t("book_search.form.query"), with: "Cached search"
      submit_global_search
      expect(page).to have_current_path(book_search_path, ignore_query: true)
      expect(Rack::Utils.parse_query(URI.parse(page.current_url).query)).to eq(
        "query" => "Cached search",
        "search_origin" => root_path
      )
      page.go_back
      expect(page).to have_current_path(root_path)
      expect(page).to have_no_css("#global-book-search-dialog[open]")
      expect(page).to have_no_css("body[style*='overflow: hidden']")
      open_global_search
    end
  end

  [ 390, 1280 ].each do |width|
    it "keeps the Group draft and selected books through paging and repeat searches at #{width}px" do
      mobile = width == 390
      books = Array.new(11) { |index| Book.create!(title: "Paged repeat #{index}") }
      replacement = Book.create!(title: "Replacement book")
      counts = [ Book.count, BookshelfEntry.count, Jjaek.count ]
      allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
      page.driver.browser.manage.window.resize_to(width, 900)
      visit group_path(group)
      fill_in "jjaek[content]", with: "Group draft survives"
      open_attachment_search
      if mobile
        expect(page).to have_css("body > header")
        expect(page).to have_field("jjaek[content]", with: "Group draft survives")
      else
        expect(page).to have_css("#book-selection-window[role='dialog'][aria-modal='false']")
        expect(page).to have_css("#book-selection-window-title", text: I18n.t("jjaek_books.selection_title"))
        expect(page).to have_css("body > header")
        expect(page).to have_css("#book-selection-selected-books")
      end
      search_attachments("Paged repeat")
      expect_attachment_search(query: "Paged repeat")
      expect(page.evaluate_script(<<~JS)).to be(true)
        (() => {
          const bounds = document.getElementById("book-selection-window").getBoundingClientRect()
          return bounds.left >= 0 && bounds.right <= window.innerWidth && bounds.top >= 0 && bounds.bottom <= window.innerHeight
        })()
      JS
      if mobile
        expect(page).to have_no_css("#global-book-search-dialog[open]")
        expect(page).to have_css("#book-selection-layout[role='dialog'][aria-modal='true'][aria-labelledby='book-selection-window-title']")
        expect(page).to have_css("#book-selection-window-title:focus", text: I18n.t("jjaek_books.mobile_selection_title"), exact_text: true)
        close_button = find("#book-selection-window button[data-action='book-selection#cancel']")
        expect(close_button).not_to match_css(":focus-visible")
        page.driver.browser.action.send_keys(:tab).perform
        expect(close_button).to match_css(":focus-visible")
        expect(close_button.evaluate_script("getComputedStyle(this).outlineStyle")).to eq("solid")
        expect(page).to have_no_css("body > header, body > footer, #jjaek-composer, #book-selection-selected-books")
        expect(page.evaluate_script(<<~JS)).to be(true)
          (() => {
            const layout = document.querySelector("#book-selection-layout")
            const bounds = layout.getBoundingClientRect()
            const scrollRegion = layout.querySelector("main")
            const search = layout.querySelector("[data-book-selection-search]")
            const footer = layout.querySelector("[data-book-selection-footer]")
            const heading = layout.querySelector("[data-book-selection-heading]").getBoundingClientRect()
            const title = layout.querySelector("#book-selection-window-title").getBoundingClientRect()
            const close = layout.querySelector("[data-action='book-selection#cancel']").getBoundingClientRect()
            const searchTop = search.getBoundingClientRect().top
            const footerBottom = footer.getBoundingClientRect().bottom
            const backgroundScroll = window.scrollY
            scrollRegion.scrollTop = scrollRegion.scrollHeight
            const separatesControls = search.getBoundingClientRect().bottom <= scrollRegion.getBoundingClientRect().top &&
              scrollRegion.getBoundingClientRect().bottom <= footer.getBoundingClientRect().top
            const controlsReachEdges = [heading, search.getBoundingClientRect(), footer.getBoundingClientRect()]
              .every(area => Math.abs(area.left - bounds.left) < 1 && Math.abs(area.right - bounds.right) < 1)
            const scrollsIndependently = scrollRegion.scrollTop > 0 && window.scrollY === backgroundScroll &&
              search.getBoundingClientRect().top === searchTop && footer.getBoundingClientRect().bottom === footerBottom
            scrollRegion.scrollTop = 0
            return Math.abs(bounds.width - window.innerWidth) < 1 &&
              Math.abs(bounds.height - window.visualViewport.height) < 1 &&
              title.right <= close.left && title.top >= close.top && title.bottom <= close.bottom &&
              heading.height === close.height && close.width >= 44 && close.height >= 44 &&
              scrollRegion.scrollWidth === scrollRegion.clientWidth && controlsReachEdges && separatesControls && scrollsIndependently
          })()
        JS
      end
      within("#book-selection-search-results") do
        expect(page).to have_css("article", count: 10)
        within("article[data-book-id='#{books.first.id}']") do
          click_button I18n.t("jjaek_books.choose")
          expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
        end
        click_link I18n.t("book_search.pagination.next")
      end
      expect_attachment_search(query: "Paged repeat", page_number: 2, book_ids: [ books.first.id ])
      within("#book-selection-window") do
        if mobile
          expect(page).to have_no_css("#book-selection-selected-books")
          click_button I18n.t("jjaek_books.selected_count", count: 1, max: 5)
        end
        expect(page).to have_css("#book-selection-selected-books", text: books.first.title)
        if mobile
          click_button I18n.t("jjaek_books.selected_count", count: 1, max: 5)
          expect(page).to have_no_css("#book-selection-selected-books")
        end
      end
      if mobile
        page.current_window.resize_to(1280, 900)
        expect(page).to have_css("#book-selection-window[aria-modal='false'] #book-selection-selected-books", text: books.first.title)
        page.current_window.resize_to(390, 900)
        expect(page).to have_css("#book-selection-layout[aria-modal='true']")
        expect(page).to have_button(I18n.t("jjaek_books.selected_count", count: 1, max: 5))
      end
      search_attachments("Replacement")
      expect_attachment_search(query: "Replacement", book_ids: [ books.first.id ])
      within("#book-selection-search-results") do
        expect(page).to have_text(I18n.t("book_search.pagination.page", page: 1))
        within("article[data-book-id='#{replacement.id}']") do
          click_button I18n.t("jjaek_books.choose")
          expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
        end
      end
      within("#book-selection-window") { click_button I18n.t("jjaek_books.finish_selection") }
      expect(page).to have_current_path(group_path(group))
      expect(page).to have_no_css("#book-selection-window")
      expect(page).to have_field("jjaek[content]", with: "Group draft survives")
      expect_composer(book: books.first, group_context: group)
      expect_composer(book: replacement, group_context: group)
      expect(page.all("#jjaek-attached-books input[name='selected_books[]']", visible: :all).map(&:value))
        .to eq([ "", books.first.id.to_s, replacement.id.to_s ])
      expect([ Book.count, BookshelfEntry.count, Jjaek.count ]).to eq(counts)

      open_global_search
      within("#global-book-search-dialog") do
        expect(page).to have_field(I18n.t("book_search.form.query"), with: "")
        expect(page).to have_no_css("input[name='group_id']", visible: :all)
        click_button I18n.t("book_search.actions.close"), enable_aria_label: true
      end
      expect(page).to have_field("jjaek[content]", with: "Group draft survives")
      open_attachment_search
      if mobile
        within("#global-book-search-dialog") do
          fill_in "global-book-search-query", with: "Abandoned query"
          click_button I18n.t("book_search.actions.close"), enable_aria_label: true
        end
        expect(page).to have_current_path(group_path(group))
        expect(page).to have_css("#jjaek-composer [data-book-selection-open]:focus")
        expect(page).to have_no_css("#book-selection-window, #global-book-search-dialog[open]")
        expect(page).to have_field("jjaek[content]", with: "Group draft survives")
        expect_composer(book: books.first, group_context: group)
        expect_composer(book: replacement, group_context: group)

        open_attachment_search
        expect(page).to have_field("global-book-search-query", with: "")
        search_attachments("No matching attachments")
        expect_attachment_search(query: "No matching attachments", book_ids: [ books.first.id, replacement.id ])
        expect(page).to have_text(I18n.t("book_search.empty.title"))
      end
      within("#book-selection-window") do
        click_button I18n.t("jjaek_books.selected_count", count: 2, max: 5) if mobile
        expect(page).to have_text(books.first.title, count: 1)
        expect(page).to have_text(replacement.title, count: 1)
        click_button I18n.t("jjaek_books.finish_selection")
      end
      expect(page).to have_no_css("#book-selection-window")
    end
  end

  it "preserves selection and draft through simultaneous selection and search errors before publishing" do
    book = Book.create!(title: "Stored search book")
    candidate = Book.create!(title: "Stored search candidate")
    counts = [ Book.count, BookshelfEntry.count ]
    allow(BookSearches::SearchService).to receive(:call).and_raise(BookSearches::KakaoAdapter::Error)
    visit group_path(group)
    fill_in "jjaek[content]", with: "Group note despite external failure"
    attach_file("jjaek-photo-picker", Rails.root.join("app/assets/images/avatars/user_profile_01_128.png"), make_visible: true)
    expect(page).to have_css("[data-new-photo] img[src^='blob:']", count: 1)
    open_attachment_search
    search_attachments("Stored search")
    expect_attachment_search(query: "Stored search")
    within("#book-selection-search-results") do
      expect(page).to have_text(I18n.t("search_ui.external_unavailable"))
      within("article[data-book-id='#{book.id}']") do
        click_button I18n.t("jjaek_books.choose")
        expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
      end
    end
    within("#book-selection-search-results article[data-book-id='#{candidate.id}']") do
      select_button = find_button(I18n.t("jjaek_books.choose"))
      input = select_button.find(:xpath, "./ancestor::form[1]//input[@name='book_id']", visible: :all)
      page.execute_script("arguments[0].value = 'invalid'", input)
      click_button I18n.t("jjaek_books.choose")
    end
    expect(page).to have_css("#book-selection-alert", text: I18n.t("jjaek_books.invalid_selection"))
    within("#book-selection-search-results") do
      expect(page).to have_css("[role='status']", text: I18n.t("search_ui.external_unavailable"), count: 1)
      within("article[data-book-id='#{book.id}']") do
        expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
      end
      within("article[data-book-id='#{candidate.id}']") do
        expect(page).to have_button(I18n.t("jjaek_books.choose"), disabled: false)
      end
    end
    within("#flash-messages", visible: :all) do
      expect(page).to have_no_text(I18n.t("jjaek_books.invalid_selection"))
      expect(page).to have_no_text(I18n.t("book_search.errors.generic"))
    end
    expect(page).to have_field("jjaek[content]", with: "Group note despite external failure", visible: :all)
    expect(page.evaluate_script("new FormData(document.getElementById('jjaek-publish-form')).getAll('jjaek[photo_files][]').filter(file => file.size > 0).length")).to eq(1)
    within("#book-selection-window") { click_button I18n.t("jjaek_books.finish_selection") }
    expect(page).to have_current_path(group_path(group))
    expect_composer(book:, group_context: group)
    expect(page).to have_field("jjaek[content]", with: "Group note despite external failure")
    expect(page).to have_css("[data-new-photo] img[src^='blob:']", count: 1)
    within("#jjaek-composer") { click_button I18n.t("jjaeks.actions.publish_short") }
    expect(page).to have_css("#feed-items article", text: "Group note despite external failure")
    post = user.jjaeks.find_by!(content: "Group note despite external failure")
    expect(post.group).to eq(group)
    expect(post.attached_books).to eq([ book ])
    expect(post.photos.count).to eq(1)
    expect([ Book.count, BookshelfEntry.count ]).to eq(counts)
    within("#jjaek_#{post.id}") { expect(page).to have_link(book.title) }
  end

  it "adds directly to the default shelf without a dialog when there is only one bookshelf" do
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "Single shelf result", url: "https://example.com/single-shelf-result" } ],
      meta: { is_end: true }
    )
    visit root_path
    open_global_search
    fill_in I18n.t("book_search.form.query"), with: "Single shelf"
    submit_global_search
    search_path = book_search_path(query: "Single shelf", search_origin: root_path)
    expect_search_url(search_path)

    within("article") do
      expect(page).to have_no_css("dialog", visible: :all)
      click_button I18n.t("book_search.actions.add_to_shelf")
      expect(page).to have_button(I18n.t("book_search.actions.in_shelf"), disabled: true)
    end
    expect_search_url(search_path)
    book = Book.find_by!(title: "Single shelf result")
    expect(user.bookshelf_entries.find_by!(book: book).bookshelf).to eq(user.default_bookshelf)
  end

  it "selects a bookshelf and updates only the card while keeping the global search context" do
    shelf = user.bookshelves.create!(name: "모바일에서도 줄바꿈하는 긴 책장 이름" * 3, visibility: :private)
    stored_book = Book.create!(title: "Shelf selection stored")
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "Shelf selection external", url: "https://example.com/shelf-selection" } ],
      meta: { is_end: true }
    )
    visit root_path
    open_global_search
    fill_in I18n.t("book_search.form.query"), with: "Shelf selection"
    submit_global_search
    search_path = book_search_path(query: "Shelf selection", search_origin: root_path)
    expect_search_url(search_path)
    card = find("article", text: "Shelf selection external")
    card_id = card["id"]
    dialog_id = "#{card_id}_shelf_dialog"
    within(card) { click_button I18n.t("book_search.actions.add_to_shelf") }
    expect(page).to have_css("dialog[open]", count: 1)
    within("##{dialog_id}") do
      expect(page).to have_checked_field(user.default_bookshelf.name)
      find("input[type='radio'][checked]").send_keys(:escape)
    end
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_css("button[aria-controls='#{dialog_id}']:focus")
    within("##{card_id}") { click_button I18n.t("book_search.actions.add_to_shelf") }
    within("##{dialog_id}") do
      choose shelf.name
      click_button I18n.t("book_search.actions.add_to_shelf")
    end

    within("##{card_id}") do
      expect(page).to have_button(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name), disabled: true)
      expect(page).to have_no_button(I18n.t("book_search.actions.add_to_shelf"))
    end
    expect_search_url(search_path)
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_no_css("body[style*='overflow: hidden']")
    expect(page).to have_css("article", count: 2)
    within(find("article", text: stored_book.title)) { expect(page).to have_button(I18n.t("book_search.actions.add_to_shelf")) }
    entry = user.bookshelf_entries.find_by!(book: Book.find_by!(title: "Shelf selection external"))
    expect(entry.bookshelf).to eq(shelf)
    expect(entry.book_activities.where(action: :added_to_shelf).count).to eq(1)
    return_path = book_search_path(query: "Shelf selection", page: 1, search_origin: root_path)
    within("##{card_id}") do
      expect(page).to have_link(I18n.t("book_search.actions.open_internal"), href: book_path(entry.book, return_to: return_path))
    end
  end

  it "registers an external attachment in a chosen shelf without losing the Group draft or other attachments" do
    # External attachment tokens must survive across selection and publication requests.
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    shelf = user.bookshelves.create!(name: "모바일에서도 줄바꿈하는 긴 책장 이름" * 3, visibility: :private)
    stored_book = Book.create!(title: "Shelf selection stored")
    external_title = "Shelf selection external #{'LongUnbrokenTitle' * 6}"
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: external_title, url: "https://example.com/shelf-selection" } ],
      meta: { is_end: true }
    )
    visit group_path(group)
    fill_in "jjaek[content]", with: "Group attachment shelf draft"
    open_attachment_search
    search_attachments("Shelf selection")
    expect_attachment_search(query: "Shelf selection")
    within("#book-selection-search-results") do
      expect(page).to have_css("article", count: 2)
      [ external_title, stored_book.title ].each do |title|
        within(find("article", text: title)) do
          click_button I18n.t("jjaek_books.choose")
          expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
        end
      end
    end
    within("#book-selection-window") { click_button I18n.t("jjaek_books.finish_selection") }
    expect(page).to have_current_path(group_path(group))
    expect_composer(book: stored_book, group_context: group)
    expect(Book.find_by(title: external_title)).to be_nil
    expect(user.bookshelf_entries).to be_empty
    row = find("#jjaek-attached-books [data-book-key]", text: external_title)
    row_key = row["data-book-key"]
    browser = page.driver.browser
    begin
      [ 320, 360, 390, 430, 639, 640, 768, 1280 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(row.evaluate_script(<<~JS)).to be(true), "Unexpected attachment button style or layout at #{width}px"
          (() => {
            const bounds = this.getBoundingClientRect()
            const title = this.querySelector('p')
            const info = title.parentElement.getBoundingClientRect()
            const shelfButton = this.querySelector('button[aria-haspopup="dialog"]')
            const removeButton = this.querySelector('[data-attachment-remove]')
            const buttons = [shelfButton, removeButton]
            const shelf = shelfButton.getBoundingClientRect()
            const remove = removeButton.getBoundingClientRect()
            const buttonsFit = [shelf, remove].every(box =>
              box.width >= 44 && box.height >= 44 && box.left >= bounds.left && box.right <= bounds.right
            ) && shelf.height === remove.height && shelf.top < remove.bottom && remove.top < shelf.bottom &&
              this.scrollWidth <= this.clientWidth
            if (!buttonsFit) return false

            const gap = remove.left - shelf.right
            if (#{width < 640}) {
              const compactSurfaces = buttons.every(button => {
                const height = parseFloat(getComputedStyle(button, '::before').height)
                return height >= 32 && height <= 34
              })
              return compactSurfaces && Math.abs(gap - 8) < 1 && Math.abs(remove.right - info.right) < 1 &&
                shelf.top >= info.bottom && title.scrollWidth > title.clientWidth
            }

            const standardButtons = buttons.every(button => {
              const style = getComputedStyle(button)
              return style.fontSize === '14px' && style.paddingInlineStart === '16px' &&
                style.paddingInlineEnd === '16px' && style.paddingBlockStart === '8px' &&
                style.borderTopWidth === '1px' && getComputedStyle(button, '::before').content === 'none'
            })
            return standardButtons && Math.abs(gap - 12) < 1 && shelf.left >= info.right &&
              shelf.top < info.bottom && info.top < shelf.bottom
          })()
        JS
      end
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
    dialog_id = row.find("button", text: I18n.t("jjaek_books.add_to_shelf"))["aria-controls"]
    within(row) { click_button I18n.t("jjaek_books.add_to_shelf") }
    within("##{dialog_id}") do
      expect(page).to have_checked_field(user.default_bookshelf.name)
      find("input[type='radio'][checked]").send_keys(:escape)
    end
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_css("button[aria-controls='#{dialog_id}']:focus")
    expect(page).to have_field("jjaek[content]", with: "Group attachment shelf draft")
    within(row) { click_button I18n.t("jjaek_books.add_to_shelf") }
    within("##{dialog_id}") do
      choose shelf.name
      click_button I18n.t("book_search.actions.add_to_shelf")
    end
    expect(page).to have_no_css("dialog[open]")
    expect(page).to have_no_css("body[style*='overflow: hidden']")
    expect(page).to have_current_path(group_path(group))
    expect(page).to have_field("jjaek[content]", with: "Group attachment shelf draft")
    within("#jjaek-attached-books [data-book-key='#{row_key}']") do
      expect(page).to have_button(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name), disabled: true)
      expect(page).to have_no_button(I18n.t("jjaek_books.add_to_shelf"))
    end
    within("#jjaek-attached-books [data-book-key='#{stored_book.id}']") do
      expect(page).to have_button(I18n.t("jjaek_books.add_to_shelf"))
    end
    external_book = Book.find_by!(title: external_title)
    entry = user.bookshelf_entries.find_by!(book: external_book)
    expect(entry.bookshelf).to eq(shelf)
    expect(entry.book_activities.where(action: :added_to_shelf).count).to eq(1)
    expect(user.bookshelf_entries.exists?(book: stored_book)).to be(false)
    expect(user.jjaeks.where(content: "Group attachment shelf draft")).to be_empty
    expect_composer(book: stored_book, group_context: group)
    within("#jjaek-composer") { click_button I18n.t("jjaeks.actions.publish_short") }
    expect(page).to have_css("#feed-items article", text: "Group attachment shelf draft")
    post = user.jjaeks.find_by!(content: "Group attachment shelf draft")
    expect(post.group).to eq(group)
    expect(post.attached_books).to eq([ external_book, stored_book ])
    expect(Book.where(title: external_book.title).count).to eq(1)
  end

  it "previews and registers an external result globally and keeps the Group as its return origin" do
    allow(BookSearches::SearchService).to receive(:call).and_return(
      results: [ { title: "New search book", url: "https://example.com/new-search" } ],
      meta: { pageable_count: 1, is_end: true }
    )
    search_path = book_search_path(page: 1, query: "New search", search_origin: group_path(group))
    visit group_path(group)
    open_global_search
    fill_in I18n.t("book_search.form.query"), with: "New search"
    submit_global_search
    click_link I18n.t("book_search.actions.open_internal")
    expect(page).to have_current_path(%r{\A/books/lookup}, ignore_query: true)
    expect(Book.find_by(title: "New search book")).to be_nil
    find("button[aria-controls='book-shelf-dialog']").click
    expect(page).to have_css("dialog#book-shelf-dialog[open]")

    within("dialog#book-shelf-dialog") do
      click_button I18n.t("bookshelf_entries.new.title")
    end

    expect(page).to have_current_path(%r{\A/books/\d+}, ignore_query: true)
    book = Book.find_by!(title: "New search book")
    expect(user.bookshelf_entries.exists?(book: book)).to be(true)

    expect(page).to have_current_path(
      book_path(book, return_to: search_path, tab: "reading")
    )
    expect(page).to have_css("#book-reading-tab[aria-selected='true']")
    expect(page).to have_no_css("#book-jjaek-form")
    find("#book-jjaeks-tab").click
    expect(page).to have_current_path(book_path(book, return_to: search_path, tab: "jjaeks"))
    open_book_composer
    expect_composer(book:)
    expect(page).to have_no_css("#jjaek-publish-form [name='jjaek[group_id]']", visible: :all)
    find("a[data-back-link]").click
    expect(page).to have_current_path(search_path)
    find("a[data-back-link]").click
    expect(page).to have_current_path(group_path(group))
  end
end
