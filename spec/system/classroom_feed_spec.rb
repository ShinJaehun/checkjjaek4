require "rails_helper"

RSpec.describe "Student classroom feed", type: :system do
  it "keeps the inline draft while choosing a book and lets the student react and comment" do
    driven_by :selenium, using: :headless_chrome

    teacher = User.create!(name: "Teacher", email: "classroom-feed-system@example.com", password: "password123!", teacher: true)
    classroom = Classroom.create!(teacher:, name: "Reading classroom", description: "Read", lifecycle_status: :active, approved_at: Time.current)
    classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
    book = Book.create!(title: "A Local Novel")
    other_book = Book.create!(title: "A Different Book")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })

    page.current_window.resize_to(1280, 900)
    visit public_student_login_path(student_login_token: classroom.student_login_token)
    find("label", text: "1번", exact_text: true).click
    fill_in "PIN", with: "0074"
    click_button "로그인"
    expect(page).to have_current_path(classroom_path(classroom))

    within("[data-classroom-title-card]") do
      identity = find("[data-classroom-title-identity]").native.rect
      description = find("[data-classroom-title-description]").native.rect
      expect(description.y).to be >= identity.y + identity.height
      expect(page).to have_no_css("[data-classroom-title-actions]")
    end

    fill_in I18n.t("jjaeks.form.jjaek_content"), with: "My #reading note"
    click_button I18n.t("jjaek_books.add")
    within("#book-selection-window") do
      fill_in "book-selection-query", with: book.title
      click_button I18n.t("book_search.form.submit")
    end
    expect(page).to have_current_path(classroom_book_selection_path(classroom), ignore_query: true)
    within("#book-selection-search-results article[data-book-id='#{book.id}']") do
      click_button I18n.t("jjaek_books.choose")
      expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
    end
    within("#book-selection-window") { click_button I18n.t("jjaek_books.finish_selection") }
    expect(page).to have_current_path(classroom_path(classroom))

    page.current_window.resize_to(390, 900)
    click_button I18n.t("jjaek_books.add")
    within("#global-book-search-dialog[open]") do
      fill_in "global-book-search-query", with: other_book.title
      click_button I18n.t("book_search.form.submit")
    end
    expect(page).to have_current_path(classroom_book_selection_path(classroom), ignore_query: true)
    expect(page).to have_css("#book-selection-layout[aria-modal='true']")
    within("#book-selection-search-results article[data-book-id='#{other_book.id}']") do
      click_button I18n.t("jjaek_books.choose")
      expect(page).to have_button(I18n.t("jjaek_books.selected"), disabled: true)
    end
    within("#book-selection-window") { click_button I18n.t("book_search.actions.close"), enable_aria_label: true }
    expect(page).to have_current_path(classroom_path(classroom))
    expect(page).to have_field(I18n.t("jjaeks.form.jjaek_content"), with: "My #reading note")
    expect(page).to have_css("#jjaek-attached-books [data-book-key='#{book.id}']")
    expect(page).to have_no_css("#jjaek-attached-books [data-book-key='#{other_book.id}']")

    page.current_window.resize_to(1280, 900)

    click_button I18n.t("jjaeks.actions.publish_short")

    within("#feed-items article") do
      expect(page).to have_content("My #reading note")
      expect(page).to have_content(book.title)
      expect(page).to have_no_content(other_book.title)
      find("button[aria-label='#{I18n.t("jjaeks.meta.likes", count: 0)}']").click
      expect(page).to have_css("button[aria-label='#{I18n.t("classroom_feed.unlike", count: 1)}'][aria-pressed='true']")
      find("summary", exact_text: I18n.t("jjaeks.meta.comments", count: 0)).click
      scroll_to(find("details[open] > turbo-frame"))
      fill_in I18n.t("comments.form.content"), with: "A comment"
      click_button I18n.t("comments.actions.submit")
      expect(page).to have_content("A comment")
      click_button I18n.t("comments.actions.close_inline")
      expect(page).to have_no_text("A comment")
      expect(page).to have_css("summary:focus")
      find("summary", exact_text: I18n.t("jjaeks.meta.comments", count: 1)).click
      expect(page).to have_text("A comment")
      page.current_window.resize_to(390, 900)
      click_button I18n.t("comments.actions.close_inline")
      expect(page).to have_no_text("A comment")
    end
  end
end
