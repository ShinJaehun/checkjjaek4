require "rails_helper"

RSpec.describe "Responsive navigation", type: :system do
  include Warden::Test::Helpers

  let(:reader) { User.create!(name: "A mobile reader with a deliberately long name", email: "mobile-nav-reader@example.com", password: "password123!") }

  after { Warden.test_reset! }

  it "keeps the mobile header controls on one row and signs out through the menu" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 800 ]
    page.driver.browser.manage.window.resize_to(390, 800)
    actor = User.create!(name: "Actor", email: "mobile-nav-actor@example.com", password: "password123!")
    jjaek = actor.jjaeks.create!(content: "A notification source")
    Notification.create!(recipient: reader, actor:, action: :profile_jjaek_created, notifiable: jjaek)
    login_as reader, scope: :user

    visit root_path

    expect(page).to have_css("header #notification-badge-container #notification-badge", text: "1", visible: true)
    expect(page).to have_css("header #notification-badge-container", count: 1, visible: :all)
    expect(find("header a[href='#{notifications_path}']")["data-turbo-prefetch"]).to eq("false")
    search_button = "header button[aria-controls='global-book-search-dialog']"
    expect(page).to have_css("#{search_button}[aria-haspopup='dialog'][aria-label='#{I18n.t("book_search.nav")}'] svg", visible: true)
    profile_link = "header a[href='#{user_path(reader)}']"
    expect(page).to have_css("#{profile_link} img", visible: true)
    expect(find(profile_link)["aria-label"]).to eq(reader.name)
    expect(page).to have_no_css("#{profile_link} span", visible: true)
    expect(page).to have_no_css("#mobile-navigation-links", visible: true)
    expect(page).to have_no_button(I18n.t("auth.actions.sign_out"))
    header_row_fits = <<~JS
      (() => {
        const header = document.querySelector('header')
        const brand = header.querySelector('a[href="#{root_path}"]')
        const search = header.querySelector('button[aria-controls="global-book-search-dialog"][aria-label]')
        const notification = header.querySelector('a[href="#{notifications_path}"]')
        const profile = header.querySelector('a[href="#{user_path(reader)}"]')
        const button = header.querySelector('button[data-mobile-navigation-target="button"]')
        const boxes = [brand, search, notification, profile, button].map((element) => element.getBoundingClientRect())
        const centerY = (box) => box.top + box.height / 2
        return header.scrollWidth <= window.innerWidth &&
          boxes.every((box) => Math.abs(centerY(box) - centerY(boxes[0])) < 2) &&
          boxes.slice(1).every((box) => box.width >= 44 && box.height >= 44) &&
          boxes.slice(1).every((box, index) => boxes[index].right <= box.left)
        })()
    JS
    expect(page.evaluate_script(header_row_fits)).to be(true)
    browser = page.driver.browser
    begin
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 800, deviceScaleFactor: 1, mobile: false)
      expect(page.evaluate_script("window.innerWidth")).to eq(320)
      expect(page.evaluate_script(header_row_fits)).to be(true)
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end

    menu_button = find("header button[data-mobile-navigation-target='button']")
    expect(menu_button["aria-controls"].split).to eq(%w[mobile-navigation-links mobile-navigation-account])
    menu_button.click
    expect(menu_button["aria-expanded"]).to eq("true")
    expect(page).to have_css("#mobile-navigation-links a[href='#{discovery_path}']", visible: true)
    expect(find("#mobile-navigation-links").evaluate_script(<<~JS)).to be(true)
      (() => {
        const menu = this.getBoundingClientRect()
        const links = Array.from(this.querySelectorAll('a'), link => link.getBoundingClientRect())

        return links.every((link, index) =>
          link.height >= 44 && link.left === menu.left && link.right === menu.right &&
          (index === 0 || links[index - 1].bottom < link.top)
        )
      })()
    JS
    expect(page).to have_css(search_button, count: 1, visible: true)
    expect(page).to have_no_css("#mobile-navigation-links button[aria-controls='global-book-search-dialog']", visible: true)
    expect(page).to have_css(profile_link, count: 1, visible: :all)
    expect(page).to have_no_css("#mobile-navigation-links a[href='#{user_path(reader)}'], #mobile-navigation-account a[href='#{user_path(reader)}']", visible: :all)
    within("#mobile-navigation-account") { expect(page).to have_button(I18n.t("auth.actions.sign_out"), visible: true) }
    expect(page.evaluate_script("document.querySelector('header').scrollWidth <= window.innerWidth")).to be(true)

    menu_button.click
    expect(menu_button["aria-expanded"]).to eq("false")
    expect(page).to have_no_css("#mobile-navigation-links", visible: true)
    expect(page).to have_css("header #notification-badge-container #notification-badge", visible: true)
    find(profile_link).click
    expect(page).to have_current_path(user_path(reader))

    find_button(I18n.t("navigation.menu"), enable_aria_label: true).click
    within("#mobile-navigation-account") { click_button I18n.t("auth.actions.sign_out") }
    expect(page).to have_current_path(new_user_session_path)
  end

  it "hides navigation and keeps invited sign-up linked back to sign-in" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 800 ]
    page.driver.browser.manage.window.resize_to(390, 800)
    admin = User.create!(name: "Invitation admin", email: "mobile-nav-inviter@example.com", password: "password123!", global_admin: true)
    invitation = RegistrationInvitation.new(email: "mobile-nav-invitee@example.com", invited_by: admin)
    token = invitation.issue_token!
    invitation.save!

    visit new_user_session_path

    expect(page).to have_no_css("header", visible: :all)
    expect(page).to have_text(I18n.t("registration_invitations.sign_in_notice"))

    visit new_user_registration_path(invitation_token: token)

    expect(page).to have_no_css("header", visible: :all)
    expect(page).to have_css("a[href='#{new_user_session_path}']", visible: true)

    visit privacy_policy_path
    within("body > header[data-controller='mobile-navigation']") do
      expect(page).to have_no_button(I18n.t("book_search.nav"), enable_aria_label: true)
      expect(page).to have_no_css("a[href='#{notifications_path}']")
      click_button I18n.t("navigation.menu")
      expect(page).to have_css("#mobile-navigation-links a[href='#{new_user_session_path}']", visible: true)
    end

    page.driver.browser.manage.window.resize_to(1280, 900)
    visit new_user_session_path

    expect(page).to have_no_css("header", visible: :all)
    expect(page).to have_text(I18n.t("registration_invitations.sign_in_notice"))

    visit new_user_registration_path(invitation_token: token)

    expect(page).to have_no_css("header", visible: :all)
    expect(page).to have_css("a[href='#{new_user_session_path}']", visible: true)
  end

  it "fits the administration menu and club card actions at narrow widths" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    admin = User.create!(name: "ClubAdministratorWithAnUnbrokenName" * 3,
                         email: "mobile-admin-inventory@example.com", password: "password123!", global_admin: true)
    owner = User.create!(name: "ClubAdministratorWithAnUnbrokenName" * 3, email: "mobile-club-owner@example.com", password: "password123!")
    group = Group.create!(name: "ClubWithAnUnbrokenName" * 4, group_admin: owner, lifecycle_status: :active)
    activity = owner.jjaeks.create!(group:, content: "Recent club activity")
    login_as admin, scope: :user

    browser = page.driver.browser
    begin
      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 900, deviceScaleFactor: 1, mobile: false)
      visit admin_groups_path
      expect(page).to have_no_css("#mobile-navigation-links", visible: true)
      expect(page).to have_css("body > header a[href='#{notifications_path}']", visible: true)
      expect(page).to have_css("body > header a[href='#{account_settings_path}']", visible: true)
      expect(page).to have_no_css("body > header [aria-controls='global-book-search-dialog']", visible: :all)
      expect(page).to have_no_button(I18n.t("auth.actions.sign_out"))
      find_button(I18n.t("navigation.menu"), enable_aria_label: true).click

      nav = find("#mobile-navigation-links")
      expect(nav.all("a").map(&:text)).to eq(
        %w[admin.users.nav admin.groups.nav classrooms.admin.nav announcements.management.system_title registration_invitations.nav].map { |key| I18n.t(key) }
      )
      expect(nav).to have_css("a[aria-current='page']", count: 1)
      expect(nav).to have_css("a[href='#{admin_groups_path}'][aria-current='page']")
      within("#mobile-navigation-account") { expect(page).to have_button(I18n.t("auth.actions.sign_out"), visible: true) }

      card = find("#admin_inventory_card_group_#{group.id}")
      expect(card.find("header h2 a").text).to eq(group.name.truncate(15))
      expect(card.find("header h2 a")["title"]).to eq(group.name)
      profile_link = card.find("[data-field='group-admin'] dd a[href='#{user_path(owner)}']")
      expect(profile_link.text).to eq(owner.name.truncate(15))
      expect(profile_link["title"]).to eq(owner.name)
      expect(card).to have_link(I18n.l(activity.created_at, format: :short), href: jjaek_path(activity))
      [ 320, 360, 390, 430 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(page.evaluate_script("window.innerWidth")).to eq(width)
        expect(nav.evaluate_script(<<~JS)).to be(true), "Administration menu does not fit at #{width}px"
          (() => {
            const menu = this.getBoundingClientRect()
            const links = Array.from(this.children, link => link.getBoundingClientRect())
            return links.length === 5 &&
              links.every((link, index) => link.left === menu.left && link.right === menu.right && link.height >= 44 &&
                (index === 0 || links[index - 1].bottom < link.top))
          })()
        JS

        expect(card.evaluate_script(<<~JS)).to be(true), "Administration club card does not fit at #{width}px"
          (() => {
            const header = this.querySelector("header")
            const name = header.querySelector("h2")
            const badges = Array.from(header.querySelectorAll("[data-group-type], [data-field='current-status']"))
            const created = header.querySelector("[data-field='created']")
            const adminName = this.querySelector("[data-field='group-admin'] dd a")
            const activity = this.querySelector("[data-field='latest-activity']").getBoundingClientRect()
            const footer = this.querySelector("footer")
            const buttons = Array.from(footer.querySelectorAll("a"), link => link.getBoundingClientRect())
            const bounds = footer.getBoundingClientRect()

            return [name, adminName].every(element =>
              element.scrollWidth <= element.clientWidth) &&
              badges.every(badge => badge.getBoundingClientRect().bottom <= created.getBoundingClientRect().top) &&
              created.getBoundingClientRect().right === header.getBoundingClientRect().right &&
              getComputedStyle(created).textAlign === "right" &&
              activity.bottom <= bounds.top && buttons.length === 3 &&
              buttons.every((button, index) => button.width >= 44 && button.height >= 44 &&
                button.top === buttons[0].top && button.left >= bounds.left &&
                (index === 0 || buttons[index - 1].right < button.left)) &&
              buttons[2].right === bounds.right
          })()
        JS
      end

      browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1280, height: 900, deviceScaleFactor: 1, mobile: false)
      expect(nav.evaluate_script("new Set(Array.from(this.children, link => link.offsetTop)).size")).to eq(1)
      expect(page).to have_css("#admin_group_inventory_table", visible: true)
      expect(page).to have_no_css("#admin_group_inventory_cards", visible: true)
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
  end

  it "keeps long identifiers and activity controls readable on narrow administration screens" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    admin = User.create!(name: "System admin", email: "admin-activity-layout@example.com", password: "password123!", global_admin: true)
    reader = User.create!(name: "ReaderWithAnUnbrokenName" * 4,
                          email: "reader-with-a-very-long-address-for-mobile-layout@example.com", password: "password123!")
    group = Group.create!(name: "ClubWithAnUnbrokenName" * 4, group_admin: reader, lifecycle_status: :active)
    activity = reader.jjaeks.create!(group:, content: "Group activity for the inventory")
    comment = activity.comments.create!(user: reader, content: "A reply in the same thread")
    Comments::Hide.new(comment, actor: admin, public_reason: "other").call!
    login_as admin, scope: :user

    browser = page.driver.browser
    resize = ->(width) { browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false) }
    widths = [ 320, 360, 390, 430 ]

    begin
      resize.call(320)
      visit admin_users_path(q: reader.email)
      card = find("#admin_inventory_card_user_#{reader.id}")
      expect(card.evaluate_script(<<~JS)).to be(true)
        (() => {
          const recent = this.querySelector("[data-field='latest-activity']").getBoundingClientRect()
          const joined = this.querySelector("time").getBoundingClientRect()
          const actions = this.querySelector("[data-field='actions']").getBoundingClientRect()
          return recent.bottom <= joined.top && joined.bottom <= actions.top
        })()
      JS

      visit admin_user_path(reader)
      expect(find("#admin_user_identity")).to have_link(I18n.t("admin.actions.activity"))

      visit content_admin_user_path(reader)
      identity = find("#admin_user_identity")
      controls = find("#admin_user_activity_controls")
      group_name = find("#timeline_card_jjaek_#{activity.id} [data-field='location'] a")

      widths.each do |width|
        resize.call(width)
        expect(page.evaluate_script("window.innerWidth")).to eq(width)
        expect(identity.evaluate_script(<<~JS)).to be(true), "User identity does not fit at #{width}px"
          (() => {
            const rect = element => element.getBoundingClientRect()
            const name = this.querySelector("h1")
            const email = this.querySelector("[data-field='email']")
            const date = rect(this.querySelector("[data-field='joined-at']"))
            const badges = Array.from(this.querySelectorAll("[data-role], [data-field='account-status']"), rect)
            const avatar = rect(this.querySelector("img"))
            const action = rect(this.querySelector("[data-field='title-actions'] a"))
            const nameStyle = getComputedStyle(name)
            return avatar.width === 64 && name.title === name.textContent && nameStyle.textOverflow === "ellipsis" &&
              name.scrollWidth > name.clientWidth && rect(name).height <= parseFloat(nameStyle.lineHeight) + 1 &&
              rect(email).height > parseFloat(getComputedStyle(email).lineHeight) && email.scrollWidth <= email.clientWidth &&
              badges.every(badge => badge.top >= rect(email).bottom && badge.bottom <= date.top) &&
              date.bottom <= action.top && action.height >= 44 && action.width >= 44
          })()
        JS
        expect(group_name.text).to eq(group.name.truncate(15))
        expect(group_name["title"]).to eq(group.name)
        expect(group_name.evaluate_script("this.scrollWidth <= this.clientWidth")).to be(true)
        expect(controls.evaluate_script(<<~JS)).to be(true), "Activity filters are too small at #{width}px"
          Array.from(this.querySelectorAll("nav a, form a, input[type='search'], input[type='submit'], select"), element => {
            const box = element.getBoundingClientRect()
            return box.height >= 44 && box.width >= 44
          }).every(Boolean)
        JS
      end

      resize.call(1280)
      expect(identity.evaluate_script(<<~JS)).to be(true), "Long user name pushes the desktop title action out of place"
        (() => {
          const name = this.querySelector("h1")
          const nameBox = name.getBoundingClientRect()
          const action = this.querySelector("[data-field='title-actions'] a").getBoundingClientRect()
          return name.scrollWidth > name.clientWidth && nameBox.right <= action.left &&
            Math.abs(nameBox.top - action.top) < 1 && action.right <= this.getBoundingClientRect().right
        })()
      JS

      resize.call(320)
      visit content_admin_group_path(group)
      summary = find("#admin_group_identity")
      thread = find("#admin_group_content_cards [data-mobile-thread-id='#{activity.id}']")
      expect(thread.all("ol > li").map { |card_node| card_node["id"] }).to eq(
        [ "group_timeline_card_jjaek_#{activity.id}", "group_timeline_card_comment_#{comment.id}" ]
      )
      card = thread.find("#group_timeline_card_jjaek_#{activity.id}")
      reply_card = thread.find("#group_timeline_card_comment_#{comment.id}[data-thread-reply='true']")
      [ card, reply_card ].each do |item|
        author_link = item.find("[data-field='author'] a")
        expect(author_link.text).to eq(reader.name)
        expect(author_link["title"]).to eq(reader.name)
      end
      expect(card.all("[data-action-slot] a").map(&:text)).to eq([ I18n.t("admin.user_content.actions.direct"), I18n.t("admin.jjaeks.actions.hide") ])
      expect(reply_card.all("[data-action-slot] a").map(&:text)).to eq(
        [ I18n.t("admin.user_content.actions.direct"), I18n.t("admin.jjaeks.moderation.history"), I18n.t("admin.jjaeks.actions.restore") ]
      )

      widths.each do |width|
        resize.call(width)
        expect(summary.evaluate_script(<<~JS)).to be(true), "Club details action does not fit at #{width}px"
          (() => {
            const details = this.querySelector("[data-group-identity-summary]").getBoundingClientRect()
            const actions = Array.from(this.querySelectorAll("[data-field='title-actions'] a"), link => link.getBoundingClientRect())
            return actions.length === 2 && actions.every(action => details.bottom <= action.top && action.height >= 44 && action.width >= 44) &&
              Math.abs(Math.max(...actions.map(action => action.right)) - details.right) < 1
          })()
        JS
        expect(thread.evaluate_script(<<~JS)).to be(true), "Club reply is not nested at #{width}px"
          (() => {
            const [root, reply] = this.querySelectorAll("ol > li")
            const rootBox = root.getBoundingClientRect()
            const replyBox = reply.getBoundingClientRect()
            return rootBox.bottom <= replyBox.top && replyBox.left > rootBox.left &&
              Math.abs(replyBox.right - rootBox.right) < 1 && parseFloat(getComputedStyle(reply).borderInlineStartWidth) > 0 &&
              rootBox.left >= 0 && rootBox.right <= window.innerWidth
          })()
        JS
        [ card, reply_card ].each do |item|
          expect(item.evaluate_script(<<~JS)).to be(true), "Club activity card does not fit at #{width}px"
            (() => {
              const rect = element => element.getBoundingClientRect()
              const near = (first, second) => Math.abs(first - second) < 1
              const author = this.querySelector("[data-field='author']")
              const name = author.querySelector("a")
              const nameStyle = getComputedStyle(name)
              const avatar = author.querySelector("img")
              const metadata = this.querySelector("[data-field='content-meta']")
              const body = this.querySelector("[data-field='body']")
              const grid = this.querySelector("[data-content-action-grid]")
              const slots = Array.from(grid.children)
              return [this, author, metadata, body, grid].every(element => element.scrollWidth <= element.clientWidth + 1) &&
                nameStyle.textOverflow === "ellipsis" &&
                nameStyle.overflowX === "hidden" &&
                nameStyle.whiteSpace === "nowrap" &&
                name.scrollWidth > name.clientWidth &&
                rect(name).right <= rect(author).right + 1 &&
                rect(avatar).right <= rect(name).left &&
                rect(author).bottom <= rect(metadata).top && rect(metadata).bottom <= rect(body).top &&
                getComputedStyle(metadata).flexWrap === "wrap" && rect(body).bottom <= rect(grid).top &&
                near(rect(grid).right, rect(body).right) && slots.length === 3 && slots.every((slot, index) => {
                  const box = rect(slot)
                  const link = slot.querySelector("a")
                  if (!near(box.top, rect(slots[0]).top) || !near(box.width, rect(slots[0]).width)) return false
                  if (index > 0 && rect(slots[index - 1]).right >= box.left) return false
                  if (!link) return true
                  const button = rect(link)
                  return button.height >= 44 && button.width >= 44 && near(button.left, box.left) && near(button.right, box.right) &&
                    link.scrollWidth <= link.clientWidth + 1
                })
            })()
          JS
        end
      end
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
  end

  it "keeps the desktop operations links and fixed administrator identity on one row" do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1280, 900 ]
    page.driver.browser.manage.window.resize_to(1280, 900)
    admin = User.create!(name: ("Global administrator with a deliberately long account name " * 3).strip,
                         email: "mobile-nav-admin@example.com", password: "password123!", global_admin: true)
    login_as admin, scope: :user

    visit root_path

    expect(page).to have_current_path(admin_root_path)
    expect(page).to have_no_css("header button[data-mobile-navigation-target='button']", visible: true)
    expect(page).to have_css("body > header a[href='#{admin_root_path}'] img", visible: true)
    expect(all("#mobile-navigation-links a").map { |link| URI.parse(link[:href]).path }).to eq(
      [ admin_users_path, admin_groups_path, admin_classrooms_path, admin_managed_announcements_path, admin_registration_invitations_path ]
    )
    expect(page).to have_no_css("body > header [aria-controls='global-book-search-dialog']", visible: :all)
    expect(page).to have_css("header a[href='#{notifications_path}']", visible: true)
    settings_link = "header a[href='#{account_settings_path}']"
    expect(page).to have_css(settings_link, text: I18n.t("users.platform_operator_name"), visible: true)
    expect(page).to have_css("#{settings_link} img[src*='system_admin_128']", visible: true)
    expect(find(settings_link)["aria-label"]).to include(I18n.t("settings.nav"))
    expect(page).to have_button(I18n.t("auth.actions.sign_out"), visible: true)
    expect(page.evaluate_script("document.querySelector('header').scrollWidth <= window.innerWidth")).to be(true)

    header = find("body > header[data-controller='mobile-navigation']")
    browser = page.driver.browser
    begin
      [ 1024, 1280, 1440 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(page.evaluate_script("window.innerWidth")).to eq(width)
        expect(header.evaluate_script(<<~JS)).to be(true), "Desktop header does not fit at #{width}px"
          (() => {
            const logo = this.querySelector('a[href="#{admin_root_path}"]')
            const links = Array.from(this.querySelectorAll('#mobile-navigation-links a'))
            const notifications = this.querySelector('a[href="#{notifications_path}"]')
            const account = this.querySelector('a[href="#{account_settings_path}"]')
            const logout = this.querySelector('#mobile-navigation-account button')
            const name = account.querySelector('span')
            const boxes = [logo, ...links, notifications, account, logout].map(control => control.getBoundingClientRect())
            const centerY = box => (box.top + box.bottom) / 2

            return name.clientWidth > 0 && name.scrollWidth <= name.clientWidth &&
              links.every(link => getComputedStyle(link).whiteSpace === 'nowrap') && this.scrollWidth <= window.innerWidth &&
              boxes.every((box, index) => box.width > 0 && Math.abs(centerY(box) - centerY(boxes[0])) < 2 &&
                (index === 0 || boxes[index - 1].right <= box.left))
          })()
        JS
      end
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end
  end
end
