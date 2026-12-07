require "rails_helper"

RSpec.describe "Editing existing content in multiple tabs", type: :system do
  include Warden::Test::Helpers

  let(:author) { User.create!(name: "Reader", email: "content-edit-tabs@example.com", password: "password123!") }
  let(:book) { Book.create!(title: "Reading notes") }
  let(:entry) { author.bookshelf_entries.create!(book:) }
  let(:note) { entry.user_book.book_notes.create!(title: "First note", body: "Saved body") }
  let(:jjaek) { author.jjaeks.create!(content: "First post") }

  before do
    driven_by :selenium, using: :headless_chrome
    login_as author, scope: :user
  end

  after { Warden.test_reset! }

  it "locks a Jjaek through a Turbo validation error and releases it after save" do
    path = edit_jjaek_path(jjaek)
    other = author.jjaeks.create!(content: "Another post")
    visit path
    expect(page).to have_field("jjaek[content]", with: "First post")
    fill_in "jjaek[content]", with: ""
    click_button I18n.t("jjaeks.actions.save")
    expect(page).to have_css("[data-content-error-type='blank']")
    expect(page).to have_css("input[name='jjaek[edit_version]'][value='#{jjaek.edit_version}']", visible: :all)

    second_tab = open_new_window
    within_window(second_tab) do
      visit path
      expect(page).to have_text(I18n.t("content_edit.locked"))
      expect(page).to have_css("#jjaek-publish-form[inert]", visible: :all)

      visit edit_jjaek_path(other)
      fill_in "jjaek[content]", with: "A separate edit"
      click_button I18n.t("jjaeks.actions.save")
      expect(page).to have_current_path(jjaek_path(other), ignore_query: true)
      visit new_jjaek_path
      fill_in "jjaek[content]", with: "A new post from this tab"
      click_button I18n.t("jjaeks.actions.publish_short")
      expect(page).to have_text("A new post from this tab")
    end

    fill_in "jjaek[content]", with: "First post saved"
    click_button I18n.t("jjaeks.actions.save")
    expect(page).to have_current_path(jjaek_path(jjaek), ignore_query: true)
    within_window(second_tab) do
      visit path
      expect(page).to have_field("jjaek[content]", with: "First post saved")

      page.execute_script("Turbo.visit(arguments[0])", root_path)
      expect(page).to have_current_path(root_path)
    end
    visit path
    expect(page).to have_field("jjaek[content]", with: "First post saved")
  end

  it "only locks a reading note when its editor opens and releases it on cancel" do
    path = book_book_note_path(book, note)
    visit path
    expect(page).to have_text("Saved body")
    expect(page).to have_no_css("#book-note-editor[open]")

    second_tab = open_new_window
    within_window(second_tab) do
      visit path
      click_button I18n.t("book_notes.edit")
      expect(page).to have_css("#book-note-editor[open]")
    end

    click_button I18n.t("book_notes.edit")
    expect(page).to have_text(I18n.t("content_edit.locked"))
    expect(page).to have_no_css("#book-note-editor[open]")

    within_window(second_tab) do
      click_button I18n.t("book_notes.cancel")
      expect(page).to have_no_css("#book-note-editor[open]")
    end

    click_button I18n.t("book_notes.edit")
    expect(page).to have_css("#book-note-editor[open]")
  end

  it "closes a conflicted reading note editor, shows the latest content, and releases the lock" do
    path = book_book_note_path(book, note)
    visit path
    click_button I18n.t("book_notes.edit")
    within("#book-note-editor[open]") do
      fill_in I18n.t("book_notes.title"), with: "Discard this note draft"
    end

    note.update!(title: "Latest note title", body: "Latest note body")
    click_button I18n.t("book_notes.save")

    expect(page).to have_css("#flash-messages", text: I18n.t("content_edit.conflict"))
    expect(page).to have_no_css("#book-note-editor[open]")
    expect(page).to have_css(".book-note-title", text: "Latest note title")
    expect(page).to have_css(".book-note-body", text: "Latest note body")

    second_tab = open_new_window
    within_window(second_tab) do
      visit path
      click_button I18n.t("book_notes.edit")
      within("#book-note-editor[open]") do
        expect(page).to have_field(I18n.t("book_notes.title"), with: "Latest note title")
      end
    end
  end
end
