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

  it "keeps desktop member actions on the same row when a long name is truncated" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    admin = User.create!(name: "Club admin", email: "desktop-member-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: admin, name: "Readers", group_type: :public_group)
    long_name_member = User.create!(name: "VeryLongClubMemberName" * 8, email: "desktop-long-member@example.com", password: "password123!")
    short_name_member = User.create!(name: "Reader", email: "desktop-short-member@example.com", password: "password123!")
    long_name_membership = group.group_memberships.create!(user: long_name_member, status: :active)
    short_name_membership = group.group_memberships.create!(user: short_name_member, status: :active)
    GroupMemberships::SuspendActivity.new(long_name_membership, actor: admin, public_reason: "Club rule").call!
    login_as admin, scope: :user

    visit group_members_path(group)

    [ 768, 1280 ].each do |width|
      page.current_window.resize_to(width, 900)
      [ long_name_membership, short_name_membership ].each do |membership|
        row = find("#group_membership_#{membership.id}")
        expect(row).to have_link(membership.user.name, href: user_path(membership.user))
        expect(row).to have_css("[data-member-action]", count: 3)
        expect(row.find("a[href='#{user_path(membership.user)}']")["title"]).to eq(membership.user.name)

        layout = row.evaluate_script(<<~JS)
          (() => {
            const name = this.querySelector("a[title]")
            const avatar = this.querySelector("img").getBoundingClientRect()
            const badges = Array.from(this.querySelectorAll("[data-membership-role], [data-activity-status]"), badge => badge.getBoundingClientRect())
            const actions = Array.from(this.querySelectorAll("[data-member-action]"), action => action.getBoundingClientRect())
            const centerY = rect => (rect.top + rect.bottom) / 2
            const nameBox = name.getBoundingClientRect()
            return {
              truncated: name.scrollWidth > name.clientWidth,
              ellipsis: getComputedStyle(name).textOverflow === "ellipsis",
              fits: avatar.width === 40 && avatar.right <= nameBox.left && nameBox.width > 0 &&
                nameBox.right <= badges[0].left && badges[0].right <= badges[1].left &&
                badges[1].right <= actions[0].left && actions.at(-1).right <= this.getBoundingClientRect().right,
              sameRow: [nameBox, ...badges, ...actions].every(rect => Math.abs(centerY(rect) - centerY(avatar)) < 1)
            }
          })()
        JS
        expect(layout).to eq(
          "truncated" => (membership == long_name_membership), "ellipsis" => true, "fits" => true, "sameRow" => true
        ), "Member layout does not fit at #{width}px"
      end
    end
  end

  it "keeps admin transfer cards and long names within the available width" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    admin = User.create!(name: "VeryLongClubAdminName" * 8, email: "transfer-layout-admin@example.com", password: "password123!")
    long_name_member = User.create!(name: "VeryLongClubMemberName" * 8, email: "transfer-layout-long@example.com", password: "password123!")
    short_name_member = User.create!(name: "Reader", email: "transfer-layout-short@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: admin, name: "Readers", group_type: :public_group)
    [ long_name_member, short_name_member ].each { |member| group.group_memberships.create!(user: member, status: :active) }
    login_as admin, scope: :user

    visit new_group_admin_transfer_request_path(group)

    admin_name = find("[data-group-action-context] span[title]")
    expect(admin_name[:title]).to eq(admin.name)
    long_card = find("[data-admin-transfer-candidate]", text: long_name_member.name)
    short_card = find("[data-admin-transfer-candidate]", text: short_name_member.name)
    browser = page.driver.browser

    begin
      [ 320, 1280 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(admin_name.evaluate_script(<<~JS)).to be(true), "Current admin name does not fit at #{width}px"
          (() => {
            const row = this.parentElement
            const avatar = row.querySelector("img").getBoundingClientRect()
            const name = this.getBoundingClientRect()
            const style = getComputedStyle(this)
            return avatar.width === 32 && avatar.right <= name.left && name.width > 0 &&
              name.right <= row.getBoundingClientRect().right && style.whiteSpace === "nowrap" &&
              style.textOverflow === "ellipsis" && this.scrollWidth > this.clientWidth
          })()
        JS

        [ long_card, short_card ].each do |card|
          layout = card.evaluate_script(<<~JS)
            (() => {
              const bounds = this.getBoundingClientRect()
              const list = this.parentElement.getBoundingClientRect()
              const section = this.closest("section").getBoundingClientRect()
              const name = this.querySelector("p[title]")
              const controls = this.querySelectorAll("img, [data-membership-role], [data-membership-status], a")
              const [avatar, ...items] = Array.from(controls, element => element.getBoundingClientRect())
              const inside = (box, container) => box.left >= container.left && box.right <= container.right
              const style = getComputedStyle(name)
              return {
                fits: inside(list, section) && inside(bounds, list) && avatar.width === 40 &&
                  name.clientWidth > 0 && items.length === 4 &&
                  [avatar, name.getBoundingClientRect(), ...items].every(box => inside(box, bounds)),
                ellipsis: style.whiteSpace === "nowrap" && style.textOverflow === "ellipsis",
                truncated: name.scrollWidth > name.clientWidth
              }
            })()
          JS
          expect(layout).to eq("fits" => true, "ellipsis" => true, "truncated" => (card == long_card)),
            "Transfer card does not fit at #{width}px"
        end
      end

      expect(long_card.find("[title='#{long_name_member.name}']")[:title]).to eq(long_name_member.name)
      within(short_card) { click_link I18n.t("groups.internal_admin_transfer.select") }
      expect(find("input[name='target_id']", visible: :all).value).to eq(short_name_member.id.to_s)
      click_link I18n.t("groups.internal_admin_transfer.change_target")
      within(find("[data-admin-transfer-candidate]", text: long_name_member.name)) do
        click_link I18n.t("groups.internal_admin_transfer.select")
      end
      expect(find("input[name='target_id']", visible: :all).value).to eq(long_name_member.id.to_s)
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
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

  it "wraps current and invited member names in the mobile administration view" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    system_admin = User.create!(name: "System admin", email: "mobile-members-system-admin@example.com", password: "password123!", global_admin: true)
    owner = User.create!(name: "Club admin", email: "mobile-members-club-admin@example.com", password: "password123!")
    member = User.create!(name: "CurrentMemberWithAnUnbrokenName" * 3, email: "mobile-current-member@example.com", password: "password123!")
    invitee = User.create!(name: "InvitedMemberWithAnUnbrokenName" * 3, email: "mobile-invited-member@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Private readers", group_type: :private_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    group.group_memberships.create!(user: invitee, status: :invited)
    GroupMemberships::SuspendActivity.new(membership, actor: owner, public_reason: "Club rule").call!
    login_as system_admin, scope: :user

    browser = page.driver.browser
    begin
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 900, deviceScaleFactor: 1, mobile: false)
      visit group_members_path(group, context: "admin")
      current = find("#group_membership_#{membership.id}")
      invitation_badge = find("[data-membership-status='invited']")
      expect(current).to have_link(member.name, href: user_path(member))
      expect(current).to have_no_css("button[aria-expanded]")
      expect(page).to have_no_button(I18n.t("group_memberships.actions.revoke"))

      [ 320, 360, 390, 430 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(current.evaluate_script(<<~JS)).to be(true), "Current member row does not fit at #{width}px"
          (() => {
            const name = this.querySelector("a[title]")
            const bounds = name.getBoundingClientRect()
            const badges = this.querySelectorAll("[data-membership-role], [data-activity-status]")
            return bounds.height > parseFloat(getComputedStyle(name).lineHeight) && name.scrollWidth <= name.clientWidth &&
              Array.from(badges).every(badge => {
                const box = badge.getBoundingClientRect()
                return box.top >= bounds.bottom && box.right <= this.getBoundingClientRect().right
              })
          })()
        JS
        expect(invitation_badge.evaluate_script(<<~JS)).to be(true), "Invited member row does not fit at #{width}px"
          (() => {
            const name = this.previousElementSibling
            const bounds = name.getBoundingClientRect()
            const badge = this.getBoundingClientRect()
            return bounds.height > parseFloat(getComputedStyle(name).lineHeight) && name.scrollWidth <= name.clientWidth &&
              badge.top >= bounds.bottom && badge.right <= this.parentElement.getBoundingClientRect().right
          })()
        JS
      end
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
  end
end
