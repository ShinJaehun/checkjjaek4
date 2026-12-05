require "rails_helper"

RSpec.describe "Responsive group member management", type: :system do
  include Warden::Test::Helpers

  after { Warden.test_reset! }

  it "discloses member actions on mobile and removes a member only after confirmation" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 900 ]
    page.current_window.resize_to(390, 900)
    admin = User.create!(name: "Club admin", email: "mobile-member-admin@example.com", password: "password123!")
    member = User.create!(name: "Club member", email: "mobile-member@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: admin, name: "Readers", group_type: :public_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    login_as admin, scope: :user

    visit group_members_path(group)

    nav = find("main nav[aria-label='#{I18n.t('groups.management.title')}']")
    expect(nav.evaluate_script("Array.from(this.children, link => link.offsetTop)").tally.values).to eq([ 2, 2 ])

    row = "#group_membership_#{membership.id}"
    toggle = "button[aria-controls='member-management-#{membership.id}']"
    remove = I18n.t("group_memberships.actions.remove")
    confirmation = I18n.t("group_memberships.management.remove_confirmation", name: member.name)

    within(row) do
      expect(page).to have_css("#{toggle}[aria-expanded='false']")
      expect(page).to have_no_button(remove)
      find(toggle).click
      expect(page).to have_css("#{toggle}[aria-expanded='true']")
      expect(page).to have_link(I18n.t("group_memberships.management.actions.suspend_activity"))
      expect(page).to have_link(I18n.t("group_member_bans.moderation.ban.submit"))
      dismiss_confirm(confirmation) { click_button remove }
      expect(page).to have_button(remove)
      find(toggle).click
      expect(page).to have_no_button(remove)
    end

    page.current_window.resize_to(1280, 900)
    within(row) do
      expect(page).to have_no_css(toggle)
      accept_confirm(confirmation) { click_button remove }
    end
    expect(page).to have_no_css(row)
    expect(GroupMembership.exists?(membership.id)).to be(false)
  end

  it "keeps the role and activity badges together below the name on mobile" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 320, 900 ]
    page.current_window.resize_to(320, 900)
    admin = User.create!(name: "Club admin", email: "mobile-layout-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: admin, name: "Readers", group_type: :public_group)
    memberships = %w[Normal Suspended].map do |state|
      member = User.create!(name: "#{state}MemberWithAVeryLongUnbrokenName", email: "mobile-layout-#{state.downcase}@example.com", password: "password123!")
      group.group_memberships.create!(user: member, status: :active)
    end
    GroupMemberships::SuspendActivity.new(memberships.last, actor: admin, public_reason: "Club rule").call!
    login_as admin, scope: :user

    visit group_members_path(group)

    admin_membership = group.group_memberships.find_by!(user: admin)
    [ admin_membership, *memberships ].each do |membership|
      row = find("#group_membership_#{membership.id}")
      expect(row).to have_link(membership.user.name, href: user_path(membership.user))
      expect(row.find("[data-activity-status]")["data-activity-status"]).to eq(membership.reload.moderation_status)
      expect(row.evaluate_script(<<~JS)).to be(true)
        (() => {
        const name = this.querySelector('a[title]').getBoundingClientRect()
        const role = this.querySelector('[data-membership-role]').getBoundingClientRect()
        const activity = this.querySelector('[data-activity-status]').getBoundingClientRect()
        const manage = this.querySelector('button[aria-expanded]')?.getBoundingClientRect()
        return name.bottom <= role.top && role.top === activity.top && role.right <= activity.left &&
          activity.right <= this.getBoundingClientRect().right &&
          (!manage || (name.right <= manage.left && name.top < manage.bottom &&
            manage.top < name.bottom && manage.bottom <= role.top))
        })()
      JS
    end
  end
end
