require "rails_helper"

RSpec.describe "Mobile touch targets", type: :system do
  include Warden::Test::Helpers

  let(:reader) { User.create!(name: "ReaderWithALongUnbrokenNameForANarrowFeed", email: "mobile-touch-reader@example.com", password: "password123!") }

  before do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 900 ]
    page.current_window.resize_to(390, 900)
    login_as reader, scope: :user
  end

  after { Warden.test_reset! }

  it "keeps edit and delete separate from the author and preserves delete confirmation" do
    jjaek = reader.jjaeks.create!(content: "Mobile feed actions")
    visit root_path

    card = find("#jjaek_#{jjaek.id}")
    expect(card).to have_link(I18n.t("jjaeks.actions.edit"), href: edit_jjaek_path(jjaek, return_to: root_path))
    expect(card.evaluate_script(<<~JS)).to be(true)
      (() => {
        const edit = this.querySelector('a[href*="/edit"]').getBoundingClientRect()
        const remove = this.querySelector('form[data-turbo-confirm] button').getBoundingClientRect()
        const author = this.querySelector('a[href="#{user_path(reader)}"]').getBoundingClientRect()

        return [edit, remove].every(box =>
          box.width >= 44 && box.height >= 44 &&
          box.top >= author.bottom && box.right <= this.getBoundingClientRect().right
        ) && remove.left - edit.right >= 12
      })()
    JS

    dismiss_confirm(I18n.t("jjaeks.confirmations.destroy")) do
      card.click_button I18n.t("jjaeks.actions.delete")
    end
    expect(page).to have_css("#jjaek_#{jjaek.id}")
  end

  it "toggles a preference from its description and saves the checkbox value" do
    visit account_settings_path

    within("#interaction-preferences") do
      title = I18n.t("settings.interactions.allows_new_followers.label")
      description = I18n.t("settings.interactions.allows_new_followers.description")
      expect(page).to have_checked_field(title)
      find("span", exact_text: description).click
      expect(page).to have_unchecked_field(title)
      click_button I18n.t("settings.actions.save")
    end
    expect(page).to have_css("#flash-messages [role='status']", text: I18n.t("settings.notices.updated"))
    expect(reader.reload.allows_new_followers).to be(false)
  end
end
