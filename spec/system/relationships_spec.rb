require "rails_helper"

RSpec.describe "Relationship management", type: :system do
  include Warden::Test::Helpers

  let!(:viewer) { User.create!(name: "Viewer", email: "relationships-viewer-system@example.com", password: "password123!") }
  let!(:friend) { User.create!(name: "긴이름" * 15, handle: "long_public_friend_handle", email: "relationships-friend-system@example.com", password: "password123!") }
  let!(:second_friend) { User.create!(name: "Second friend", email: "relationships-second-system@example.com", password: "password123!") }
  let!(:requester) { User.create!(name: "Request reader", handle: "incoming_reader", email: "relationships-incoming-system@example.com", password: "password123!") }
  let!(:rejected_requester) { User.create!(name: "Reject reader", email: "relationships-reject-system@example.com", password: "password123!") }
  let!(:addressee) { User.create!(name: "Sent reader", email: "relationships-sent-system@example.com", password: "password123!") }
  let!(:followee) { User.create!(name: "Followed reader", email: "relationships-followee-system@example.com", password: "password123!") }
  let!(:follower) { User.create!(name: "Subscriber", email: "relationships-follower-system@example.com", password: "password123!") }

  before do
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 900 ]
    BookFriendship.create!(requester: viewer, addressee: friend, status: :accepted)
    BookFriendship.create!(requester: second_friend, addressee: viewer, status: :accepted)
    BookFriendship.create!(requester: requester, addressee: viewer)
    BookFriendship.create!(requester: rejected_requester, addressee: viewer)
    BookFriendship.create!(requester: viewer, addressee: addressee)
    viewer.active_follows.create!(followee: followee)
    follower.active_follows.create!(followee: viewer)
    login_as viewer, scope: :user
  end

  after { Warden.test_reset! }

  def select_tab(tab)
    find("#relationships-tab-#{tab}").click
    expect(page).to have_css("#relationships-tab-#{tab}[aria-current='page']")
  end

  [ [ 390, 1 ], [ 768, 2 ], [ 1440, 2 ] ].each do |width, columns|
    it "shows #{columns} grid columns at #{width}px and keeps long identities within their cards" do
      page.driver.browser.manage.window.resize_to(width, 900)
      visit account_relationships_path

      expect(page).to have_css("#relationships-grid article", count: 2)
      grid = find("#relationships-grid")
      expect(grid.evaluate_script("getComputedStyle(this).gridTemplateColumns.split(' ').length")).to eq(columns)
      within(grid) do
        expect(page).to have_text(friend.name)
        expect(page).to have_text("@#{friend.handle}")
      end
      identity = grid.find("a[href='#{user_path(friend)}']")
      expect(identity["title"]).to eq(friend.name)
      name = identity.find("p", text: friend.name, exact_text: true)
      expect(name.text).to eq(friend.name)
      expect(name.evaluate_script("getComputedStyle(this).textOverflow")).to eq("ellipsis")
      expect(name.evaluate_script("this.scrollWidth > this.clientWidth")).to be(true)
      all("#relationships-grid article").each do |card|
        expect(card.evaluate_script("getComputedStyle(this).flexDirection")).to eq("row")
        expect(card.evaluate_script("this.scrollWidth <= this.clientWidth")).to be(true)
      end
    end
  end

  it "fits all relationship tabs on mobile and keeps the full labels on desktop" do
    visit account_relationships_path
    tabs = find("nav[aria-label='#{I18n.t("relationships.tabs_label")}']")
    expect(tabs).to have_css("a", count: 5)
    received = tabs.find("#relationships-tab-received_book_friend_requests")
    sent = tabs.find("#relationships-tab-sent_book_friend_requests")
    browser = page.driver.browser

    begin
      [ 320, 360, 390, 430 ].each do |width|
        browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 900, deviceScaleFactor: 1, mobile: false)
        expect(received.text.squish).to eq("#{I18n.t('relationships.mobile_tabs.received_book_friend_requests')} 2")
        expect(sent.text.squish).to eq("#{I18n.t('relationships.mobile_tabs.sent_book_friend_requests')} 1")
        expect(tabs.evaluate_script(<<~JS)).to be(true), "Relationship tabs do not fit at #{width}px"
          (() => {
            const links = Array.from(this.querySelectorAll('a'))
            const [friends, received, sent, following, followers] = links.map(link => link.getBoundingClientRect())
            return this.scrollWidth <= this.clientWidth &&
              [received, sent].every(box => box.top === friends.top && Math.abs(box.width - friends.width) < 1) &&
              friends.right <= received.left && received.right <= sent.left &&
              following.top >= friends.bottom && followers.top === following.top && following.right <= followers.left &&
              links.every(link => {
                const label = Array.from(link.children).find(child => child.getClientRects().length > 0)
                const count = link.querySelector('[id^="relationships-count-"]')
                const labelBox = label.getBoundingClientRect()
                const countBox = count.getBoundingClientRect()
                const linkBox = link.getBoundingClientRect()
                return link.offsetHeight >= 44 && link.scrollWidth <= link.clientWidth &&
                  labelBox.left >= linkBox.left && countBox.right <= linkBox.right &&
                  labelBox.right < countBox.left && Math.abs(labelBox.top - countBox.top) < 1 &&
                  Math.abs((labelBox.left + countBox.right) / 2 - (linkBox.left + linkBox.right) / 2) < 1
              })
          })()
        JS
      end
    ensure
      browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    end

    page.current_window.resize_to(1280, 900)
    expect(received.text.squish).to eq("#{I18n.t('relationships.tabs.received_book_friend_requests')} 2")
    expect(sent.text.squish).to eq("#{I18n.t('relationships.tabs.sent_book_friend_requests')} 1")
    expect(tabs.evaluate_script("getComputedStyle(this).display")).to eq("flex")
  end

  it "keeps both received request buttons on one line beside a truncated name on mobile" do
    requester.update!(name: "신청한사용자의긴이름" * 8)
    visit account_relationships_path(tab: "received_book_friend_requests")

    card = find("#relationships-grid article", text: requester.name)
    identity = card.find("a[href='#{user_path(requester)}']")
    expect(identity["title"]).to eq(requester.name)
    expect(identity.find("p", text: requester.name, exact_text: true).text).to eq(requester.name)
    within(card) do
      expect(page).to have_button(I18n.t("users.actions.accept_book_friend"))
      expect(page).to have_button(I18n.t("users.actions.reject_book_friend_request"))
    end
    layout = card.evaluate_script(<<~JS)
      (() => {
        const buttons = Array.from(this.querySelectorAll('button'))
        const rects = buttons.map(button => button.getBoundingClientRect())
        const avatar = this.querySelector('img').getBoundingClientRect()
        return {
          sameRow: Math.abs(rects[0].top - rects[1].top) < 1,
          besideIdentity: rects[0].left >= this.querySelector('a').getBoundingClientRect().right,
          centered: Math.abs((rects[0].top + rects[0].bottom) / 2 - (avatar.top + avatar.bottom) / 2) < 1,
          noWrap: buttons.every(button => getComputedStyle(button).whiteSpace === 'nowrap'),
          fits: this.scrollWidth <= this.clientWidth
        }
      })()
    JS
    expect(layout).to eq("sameRow" => true, "besideIdentity" => true, "centered" => true, "noWrap" => true, "fits" => true)
  end

  it "searches and manages requests and relationships while updating the selected tab and counts" do
    visit account_relationships_path
    select_tab("received_book_friend_requests")
    fill_in I18n.t("relationships.search.label"), with: requester.name
    click_button I18n.t("relationships.search.submit")
    expect(page).to have_css("#relationships-grid article", count: 1)
    within("#relationships-grid") { click_button I18n.t("users.actions.accept_book_friend") }
    expect(page).to have_css("#relationships-count-received_book_friend_requests", text: "1", exact_text: true)
    expect(page).to have_css("#relationships-count-book_friends", text: "3", exact_text: true)
    expect(page).to have_field(I18n.t("relationships.search.label"), with: requester.name)
    expect(page).to have_css("#relationships-tab-received_book_friend_requests[aria-current='page']")

    select_tab("book_friends")
    within("#relationships-grid") { click_button I18n.t("users.actions.remove_book_friend") }
    expect(page).to have_css("#relationships-count-book_friends", text: "2", exact_text: true)
    fill_in I18n.t("relationships.search.label"), with: ""
    click_button I18n.t("relationships.search.submit")
    expect(page).to have_css("#relationships-grid article", count: 2)
    select_tab("received_book_friend_requests")
    within("#relationships-grid") { click_button I18n.t("users.actions.reject_book_friend_request") }
    expect(page).to have_css("#relationships-count-received_book_friend_requests", text: "0", exact_text: true)

    select_tab("sent_book_friend_requests")
    within("#relationships-grid") { click_button I18n.t("users.actions.cancel_book_friend_request") }
    expect(page).to have_css("#relationships-count-sent_book_friend_requests", text: "0", exact_text: true)

    select_tab("following_users")
    within("#relationships-grid") { click_button I18n.t("users.actions.unfollow") }
    expect(page).to have_css("#relationships-count-following_users", text: "0", exact_text: true)
    select_tab("followers")
    within("#relationships-grid") do
      expect(page).to have_link(href: user_path(follower))
      expect(page).to have_no_button
    end
  end
end
