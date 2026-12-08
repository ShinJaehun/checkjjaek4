require "rails_helper"

RSpec.describe "Editing comments and announcements in multiple tabs", type: :system do
  include Warden::Test::Helpers

  let(:author) { User.create!(name: "Reader", email: "comment-edit-tabs@example.com", password: "password123!") }
  let(:jjaek) { author.jjaeks.create!(content: "Comments to edit") }
  let(:comment) { jjaek.comments.create!(user: author, content: "Saved comment") }

  before do
    driven_by :selenium, using: :headless_chrome
    login_as author, scope: :user
  end

  after { Warden.test_reset! }

  def open_comment_editor(record)
    within("#comment_#{record.id}") { click_button I18n.t("comments.actions.edit") }
  end

  def held_edit_locks
    page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      navigator.locks.query().then(({ held }) => done(held.map(({ name }) => name)));
    JS
  end

  it "blocks duplicate comment edits through validation and releases the lock after saving or canceling" do
    path = jjaek_path(jjaek)
    card = "#comment_#{comment.id}"
    visit path
    open_comment_editor(comment)
    within(card) do
      fill_in "comment[content]", with: " "
      click_button I18n.t("comments.actions.update")
      expect(page).to have_css("[data-content-error-type='blank']")
      expect(page).to have_field("comment[content]", with: " ")
      expect(page).to have_css("input[name='comment[edit_version]'][value='#{comment.edit_version}']", visible: :all)
    end
    expect(held_edit_locks).to include("comment:#{comment.id}")

    second_tab = open_new_window
    within_window(second_tab) do
      visit path
      open_comment_editor(comment)
      within(card) do
        expect(page).to have_text(I18n.t("content_edit.locked"))
        expect(page).to have_no_field("comment[content]")
      end
    end

    within(card) do
      fill_in "comment[content]", with: "Updated comment"
      click_button I18n.t("comments.actions.update")
      expect(page).to have_text("Updated comment")
      expect(page).to have_no_field("comment[content]")
    end
    expect(held_edit_locks).not_to include("comment:#{comment.id}")

    within_window(second_tab) do
      open_comment_editor(comment)
      within(card) do
        expect(page).to have_field("comment[content]", with: "Saved comment")
        expect(page).to have_no_text(I18n.t("content_edit.locked"))
        click_button I18n.t("comments.actions.cancel")
        expect(page).to have_no_field("comment[content]")
      end
      expect(held_edit_locks).not_to include("comment:#{comment.id}")
    end
  end

  it "ends a stale edit and redirects to the latest Jjaek detail with an alert" do
    card = "#comment_#{comment.id}"
    visit root_path
    within("#jjaek_#{jjaek.id}") { click_link I18n.t("jjaeks.meta.comments", count: 1) }
    open_comment_editor(comment)
    within(card) { fill_in "comment[content]", with: "Discard this draft" }

    comment.update!(content: "Latest comment")
    within(card) { click_button I18n.t("comments.actions.update") }

    expect(page).to have_current_path(jjaek_path(jjaek))
    expect(page).to have_css("#flash-messages", text: I18n.t("content_edit.conflict"))
    within(card) do
      expect(page).to have_css("[data-comment-edit-target='display']", text: "Latest comment")
      expect(page).to have_no_field("comment[content]")
      expect(page).to have_button(I18n.t("comments.actions.edit"), exact: true)
    end
    expect(held_edit_locks).not_to include("comment:#{comment.id}")
    expect(comment.reload.content).to eq("Latest comment")
  end

  it "releases the editor lock when its inline panel is closed" do
    path = jjaek_path(jjaek)
    panel = "#comments_panel_home_jjaek_#{jjaek.id}"
    comment
    visit root_path
    within("#jjaek_#{jjaek.id}") { click_link I18n.t("jjaeks.meta.comments", count: 1) }
    open_comment_editor(comment)
    within(panel) { expect(page).to have_field("comment[content]", with: "Saved comment") }

    second_tab = open_new_window
    within_window(second_tab) do
      visit path
      open_comment_editor(comment)
      within("#comment_#{comment.id}") { expect(page).to have_text(I18n.t("content_edit.locked")) }
    end

    within(panel) { click_link I18n.t("comments.actions.close_inline") }
    expect(page).to have_no_css("#{panel} article")
    expect(held_edit_locks).not_to include("comment:#{comment.id}")

    within_window(second_tab) do
      open_comment_editor(comment)
      within("#comment_#{comment.id}") { expect(page).to have_field("comment[content]", with: "Saved comment") }
    end
  end

  %i[system group].each do |scope|
    context "with a #{scope} announcement" do
      let(:author) do
        User.create!(name: "Operator", email: "announcement-edit-#{scope}@example.com", password: "password123!", global_admin: scope == :system)
      end
      let(:group) do
        Group.create!(name: "Readers", group_admin: author, lifecycle_status: :active) if scope == :group
      end

      it "retains the lock through validation, allows other work and releases it on exit" do
        announcement = Announcement.create!(author:, group:, title: "Saved title", body: "Saved body")
        other = Announcement.create!(author:, group:, title: "Another title", body: "Another body")
        management = group || :admin
        edit_path = edit_polymorphic_path([ management, :managed, announcement ])
        list_path = polymorphic_path([ management, :managed, Announcement ])
        visit edit_path
        expect(page).to have_no_css("form[data-content-edit-target='editable'][inert]")
        page.execute_script("document.querySelector('form[data-content-edit-target=editable]').noValidate = true")
        fill_in "announcement[title]", with: ""
        fill_in "announcement[body]", with: "Draft body to keep"
        click_button I18n.t("announcements.management.save")
        expect(page).to have_text(I18n.t("errors.messages.blank"))
        expect(page).to have_field("announcement[body]", with: "Draft body to keep")
        expect(page).to have_css("input[name='announcement[edit_version]'][value='#{announcement.edit_version}']", visible: :all)

        second_tab = open_new_window
        within_window(second_tab) do
          visit edit_path
          expect(page).to have_text(I18n.t("content_edit.locked"))
          expect(page).to have_css("form[data-content-edit-target='editable'][inert]")

          visit edit_polymorphic_path([ management, :managed, other ])
          fill_in "announcement[body]", with: "Separate edit"
          click_button I18n.t("announcements.management.save")
          expect(page).to have_current_path(list_path)
          fill_in "announcement[title]", with: "New announcement during editing"
          fill_in "announcement[body]", with: "New details"
          click_button I18n.t("announcements.management.save")
          expect(page).to have_text("New announcement during editing")
        end

        fill_in "announcement[title]", with: "Updated title"
        click_button I18n.t("announcements.management.save")
        expect(page).to have_current_path(list_path)

        within_window(second_tab) do
          visit edit_path
          expect(page).to have_field("announcement[title]", with: "Updated title")
          find("a[data-back-link][href='#{list_path}']").click
          expect(page).to have_current_path(list_path)
        end

        visit edit_path
        fill_in "announcement[body]", with: "Discarded draft"
        announcement.reload.update!(body: "Latest body")
        click_button I18n.t("announcements.management.save")
        expect(page).to have_css("#flash-messages", text: I18n.t("content_edit.conflict"))
        expect(page).to have_current_path(polymorphic_path([ management, :managed, announcement ]))
        expect(page).to have_text("Latest body")
        expect(page).to have_no_field("announcement[body]")

        within_window(second_tab) do
          visit edit_path
          expect(page).to have_field("announcement[body]", with: "Latest body")
          expect(page).to have_no_text(I18n.t("content_edit.locked"))
        end
      end
    end
  end
end
