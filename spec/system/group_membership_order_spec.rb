require "rails_helper"

RSpec.describe "Managing my groups", type: :system do
  include Warden::Test::Helpers

  let(:reader) { User.create!(name: "Reader", email: "group-order-ui@example.com", password: "password123!") }
  let(:owner) { User.create!(name: "Owner", email: "group-order-ui-owner@example.com", password: "password123!") }
  let!(:memberships) do
    %w[First Second Third].map.with_index(1) do |name, position|
      group = Group.create!(group_admin: owner, name:, lifecycle_status: :active)
      group.group_memberships.create!(user: reader, status: :active, position:)
    end
  end
  let(:dialog_selector) { "#group-membership-order-dialog[open]" }
  let(:save) { I18n.t("groups.membership_order.save") }
  let(:close) { I18n.t("groups.membership_order.close") }

  before do |example|
    driven_by :selenium, using: :headless_chrome, screen_size: [ 1024, 760 ] do |options|
      if example.metadata[:desktop_mouse]
        # Headless Chrome reports no native pointer even when Selenium sends mouse events.
        options.add_argument("--blink-settings=primaryPointerType=4,availablePointerTypes=4,primaryHoverType=2,availableHoverTypes=2")
      end
    end
    login_as reader, scope: :user
  end

  after do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    Warden.test_reset!
  end

  it "batches desktop drag and keyboard changes, locks the dialog during save, and refreshes the list", :desktop_mouse do
    resize_viewport(1024, 760)
    first, second, third = memberships
    first.group.update!(brand_color: "teal")
    visit groups_path
    expect(page.evaluate_script("matchMedia('(pointer: fine) and (hover: hover) and (not (any-pointer: coarse))').matches")).to be(true)
    track_order_requests
    page.execute_script(<<~JS)
      document.addEventListener("turbo:before-fetch-request", event => {
        if (event.target.id !== "group-membership-order") return
        event.preventDefault()
        window.resumeGroupOrder = event.detail.resume
      })
    JS
    dialog = open_dialog
    expect(dialog).to have_button(save, disabled: true)

    first_row = dialog.find("[data-drag-ready] #{row(first)}")
    last_row = dialog.find(row(third))
    heading = first_row.find("h4")
    page.driver.browser.action.move_to(heading.native).perform
    expect(dialog).to have_css("[data-drag-ready][data-order-mouse-input] #{row(first)}")
    expect(first_row.evaluate_script("getComputedStyle(this).cursor")).to eq("grab")
    expect(first_row.evaluate_script("getComputedStyle(this).userSelect")).to eq("none")
    expect(first_row.find("[data-membership-order-moves]", visible: :all).evaluate_script("getComputedStyle(this).opacity")).to eq("0")

    page.execute_script("arguments[0].dispatchEvent(new PointerEvent('pointerover', { bubbles: true, pointerType: 'pen' }))", heading)
    moves = first_row.find("[data-membership-order-moves]")
    expect(moves.evaluate_script("getComputedStyle(this).opacity")).to eq("1")
    expect(moves.evaluate_script("getComputedStyle(this).pointerEvents")).to eq("auto")
    expect(first_row.evaluate_script("getComputedStyle(this).cursor")).not_to eq("grab")

    page.driver.browser.action.click_and_hold(heading.native).move_by(8, 0)
        .move_to(last_row.native, 0, last_row.native.rect.height / 3).pause(duration: 0.25).release.perform
    expect(dialog).to have_css("#{row(first)}:last-child [data-group-color='teal']")
    expect(page.evaluate_script("window.getSelection().toString()")).to eq("")
    expect(dialog).to have_button(save, disabled: false)

    dialog.find_button(close, enable_aria_label: true).send_keys(:tab)
    down = dialog.find(row(second)).find_button(move_label(second, :down), enable_aria_label: true)
    expect(down).to match_css(":focus")
    expect(down.evaluate_script("getComputedStyle(this.parentElement).opacity")).to eq("1")
    down.send_keys(:enter)
    expect(dialog).to have_css("#{row(second)}:nth-child(2)")
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(0)
    expect(saved_ids).to eq(memberships.map(&:id))

    dialog.click_button save
    expect(dialog).to match_css("[aria-busy='true']")
    page.driver.browser.action.send_keys(:escape).perform
    page.execute_script('document.querySelector("#group-membership-order").requestSubmit()')
    expect(page).to have_css(dialog_selector)
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(1)
    page.execute_script("window.resumeGroupOrder()")

    expect(page).to have_no_css(dialog_selector)
    expect(page).to have_current_path(groups_path)
    expect(find("#my-groups-manage")).to match_css(":focus")
    expect(saved_ids).to eq([ third.id, second.id, first.id ])
    expect(index_names).to eq([ third, second, first ].map { |membership| membership.group.name })
  end

  it "keeps group buttons available on a wide touch screen when a mouse is also used" do
    resize_viewport(1024, 760)
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true, maxTouchPoints: 1)
    first, second, third = memberships
    visit groups_path
    dialog = open_dialog
    card = dialog.find("[data-drag-ready] #{row(first)}")
    moves = card.find("[data-membership-order-moves]")
    expect(page.evaluate_script("matchMedia('(min-width: 768px) and (any-pointer: coarse)').matches")).to be(true)
    expect(moves.evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    page.execute_script("arguments[0].dispatchEvent(new PointerEvent('pointerover', { bubbles: true, pointerType: 'mouse' }))", card.find("h4"))
    expect(card.evaluate_script("getComputedStyle(this).cursor")).to eq("grab")
    expect(moves.evaluate_script("getComputedStyle(this).pointerEvents")).to eq("auto")
    expect(moves.evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    move(dialog, first, :down)
    dialog.click_button(save)
    expect(page).to have_no_css(dialog_selector)
    expect(saved_ids).to eq([ second.id, first.id, third.id ])
  ensure
    browser&.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
  end

  it "orders and saves groups with the buttons when SortableJS cannot load" do
    resize_viewport(1024, 760)
    browser = page.driver.browser
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.setBlockedURLs", urls: [ "*sortablejs*" ])
    first, second, third = memberships
    visit groups_path
    dialog = open_dialog
    expect(page.evaluate_async_script("import('sortablejs').then(() => arguments[0](false), () => arguments[0](true))")).to be(true)
    card = dialog.find(row(first))
    browser.action.move_to(card.find("h4").native).perform
    expect(dialog).to have_no_css("[data-drag-ready]")
    expect(card.evaluate_script("getComputedStyle(this).cursor")).not_to eq("grab")
    expect(card.find("[data-membership-order-moves]").evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    move(dialog, first, :down)
    dialog.click_button(save)
    expect(page).to have_no_css(dialog_selector)
    expect(saved_ids).to eq([ second.id, first.id, third.id ])
  ensure
    browser&.execute_cdp("Network.setBlockedURLs", urls: [])
  end

  it "moves groups on mobile, discards changes through each close action, and reloads the latest order" do
    resize_viewport(320, 640)
    first, second, third = memberships
    third.update!(moderation_status: :activity_suspended)
    past = excluded_past_group
    visit groups_path
    track_order_requests
    dialog = open_dialog

    expect(dialog.find(row(first))).to have_button(move_label(first, :up), enable_aria_label: true, disabled: true)
    expect(dialog.find(row(third))).to have_button(move_label(third, :down), enable_aria_label: true, disabled: true)
    move(dialog, second, :up)
    expect(dialog).to have_css("#{row(second)}:first-child")
    expect(dialog).to have_button(save, disabled: false)
    move(dialog, second, :down)
    expect(dialog).to have_css("#{row(second)}:nth-child(2)")
    expect(dialog).to have_button(save, disabled: true)

    close_actions = [
      ->(modal) { modal.click_button(close, enable_aria_label: true) },
      ->(_modal) { page.driver.browser.action.send_keys(:escape).perform },
      ->(_modal) { page.driver.browser.action.move_to_location(4, 4).click.perform }
    ]
    close_actions.each do |close_dialog|
      move(dialog, second, :up)
      exclude(dialog, third.group)
      restore(dialog, past)
      expect(dialog).to have_css("[data-hidden-groups] #{row(third)}")
      expect(dialog).to have_css("[data-past-groups] [data-managed-group-id='#{past.id}']")
      close_dialog.call(dialog)
      expect(page).to have_no_css(dialog_selector)
      expect(find("#my-groups-manage")).to match_css(":focus")
      expect(page.evaluate_script("document.body.style.position")).to eq("")
      dialog = open_dialog
      expect(dialog).to have_css("#{row(second)}:nth-child(2)")
      expect(dialog).to have_css("#{row(third)}[data-sortable]:last-child")
      expect(dialog).to have_css("[data-hidden-groups] [data-managed-group-id='#{past.id}']")
      expect(dialog).to have_button(save, disabled: true)
    end
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(0)
    expect(saved_ids).to eq(memberships.map(&:id))
    expect(reader.group_list_hidings.pluck(:group_id)).to eq([ past.id ])

    dialog.click_button(close, enable_aria_label: true)
    GroupMembership.reorder_for!(user: reader, groups: Group.where(id: memberships.map(&:group_id)),
                                 ordered_ids: [ third.id, first.id, second.id ])
    dialog = open_dialog
    expect(dialog).to have_css("#{row(third)}:first-child")
    expect(page.evaluate_script("document.body.style.position")).to eq("fixed")

    move(dialog, first, :up)
    dialog.click_button save
    expect(page).to have_no_css(dialog_selector)
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(1)
    expect(saved_ids).to eq([ first.id, third.id, second.id ])
    expect(index_names).to eq([ first, third, second ].map { |membership| membership.group.name })
  end

  it "restores the scroll lock and viewport listeners after close, reopen, and Turbo removal" do
    resize_viewport(320, 640)
    visit groups_path
    page.execute_script(<<~JS)
      Object.assign(document.body.style, { position: "relative", top: "0px", left: "0px", width: "99%", overflow: "visible" })
    JS
    original_body_style = page.evaluate_script("document.body.style.cssText")
    original_listeners = viewport_listener_counts
    open_listeners = original_listeners.map { |count| count + 1 }

    dialog = open_dialog
    expect(page).to have_css("body[style*='position: fixed']", visible: :all)
    expect(viewport_listener_counts).to eq(open_listeners)
    dialog.click_button(close, enable_aria_label: true)
    expect(page).to have_no_css(dialog_selector)
    expect(find("#my-groups-manage")).to match_css(":focus")
    expect(page.evaluate_script("document.body.style.cssText")).to eq(original_body_style)
    expect(viewport_listener_counts).to eq(original_listeners)

    open_dialog
    expect(viewport_listener_counts).to eq(open_listeners)
    page.execute_script(<<~JS)
      document.querySelector('[data-controller~="group-membership-sort"]').id = "group-order-controller"
      Turbo.renderStreamMessage('<turbo-stream action="remove" target="group-order-controller"></turbo-stream>')
    JS

    expect(page).to have_no_css("#group-order-controller", visible: :all)
    expect(page).to have_css("body[style*='position: relative']", visible: :all)
    expect(page.evaluate_script("document.body.style.cssText")).to eq(original_body_style)
    expect(viewport_listener_counts).to eq(original_listeners)
  end

  it "wraps names and badges across all three card states inside a narrow scrolling modal" do
    resize_viewport(320, 520)
    current = memberships.second
    current.group.update!(name: "LongUnbrokenCurrentName" * 3, group_type: :private_group, operation_suspended_at: Time.current)
    current.update!(moderation_status: :activity_suspended)
    past, hidden = %w[Past Hidden].map do |state|
      group = Group.create!(group_admin: owner, name: "LongUnbroken#{state}Name" * 3, lifecycle_status: :active,
                            group_type: :private_group)
      group.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
      group
    end
    reader.group_list_hidings.create!(group: hidden)
    visit groups_path
    dialog = open_dialog
    scroller = dialog.find("[data-membership-order-scroll]")
    expect(scroller.evaluate_script("this.scrollHeight > this.clientHeight")).to be(true)

    [ current.group, past, hidden ].each do |group|
      card = dialog.find("[data-managed-group-id='#{group.id}']")
      expect(card.evaluate_script(<<~JS)).to be(true)
        (() => {
          const bounds = this.getBoundingClientRect()
          const thumbnail = this.querySelector("[role=img]").getBoundingClientRect()
          const name = this.querySelector("h4")
          const nameBounds = name.getBoundingClientRect()
          const badges = Array.from(this.querySelectorAll("h4 + div > span"), badge => badge.getBoundingClientRect())
          const buttons = Array.from(this.querySelectorAll("button"), button => button.getBoundingClientRect())
            .filter(button => button.width > 0)
          return this.scrollWidth <= this.clientWidth &&
            thumbnail.width === 48 && thumbnail.height === 48 && thumbnail.right < nameBounds.left &&
            name.scrollWidth <= name.clientWidth && name.clientHeight > parseFloat(getComputedStyle(name).lineHeight) &&
            badges.length >= 3 && badges.every(badge => badge.top >= nameBounds.bottom && badge.right <= nameBounds.right + 1) &&
            buttons.length > 0 &&
            buttons.every(button => button.width >= 44 && button.height >= 44 && button.left >= nameBounds.right && button.right <= bounds.right)
        })()
      JS
    end
    page.execute_script("arguments[0].scrollTop = arguments[0].scrollHeight", scroller)
    expect(scroller.evaluate_script("this.scrollTop")).to be > 0
    expect(dialog.find_button(save, disabled: true)).to be_visible
  end

  it "saves a combined draft in one request and restores a group to its saved slot after reopening" do
    resize_viewport(390, 760)
    first, removable, third = memberships
    removable.group.update!(brand_color: "red")
    removable.update!(moderation_status: :activity_suspended)
    restored_club = Group.create!(group_admin: owner, name: "Excluded current", lifecycle_status: :active)
    restored_membership = restored_club.group_memberships.create!(user: reader, status: :active, position: 4,
                                                                  moderation_status: :activity_suspended)
    reader.group_list_hidings.create!(group: restored_club)
    past = excluded_past_group
    visit groups_path
    track_order_requests
    dialog = open_dialog

    expect(dialog).to have_button(save, disabled: true)
    exclude(dialog, removable.group)
    expect(dialog).to have_css("[data-hidden-groups] #{row(removable)} [data-group-color='red']")
    expect(dialog).to have_button(save, disabled: false)
    restore(dialog, removable.group)
    expect(dialog).to have_css("#{row(removable)}[data-sortable]:nth-child(2) [data-group-color='red']")
    expect(dialog).to have_button(save, disabled: true)

    restore(dialog, restored_club)
    expect(dialog).to have_css("#{row(restored_membership)}[data-sortable]")
    expect(dialog).to have_button(save, disabled: false)
    dialog.click_button(I18n.t("groups.membership_order.hide_label", name: restored_club.name), enable_aria_label: true)
    expect(dialog).to have_button(save, disabled: true)

    exclude(dialog, removable.group)
    move(dialog, third, :up)
    restore(dialog, restored_club)
    restore(dialog, past)
    full_order = [ third, removable, first, restored_membership ]
    visible_order = [ third, first, restored_membership ]
    expect(current_membership_ids(dialog)).to eq(visible_order.map(&:id))
    expect(dialog).to have_css("[data-hidden-groups] #{row(removable)}")
    expect(dialog).to have_css("[data-past-groups] [data-managed-group-id='#{past.id}']")
    expect(dialog).to have_button(save, disabled: false)
    expect(index_names).to eq(memberships.map { |membership| membership.group.name })
    expect(reader.group_list_hidings.pluck(:group_id)).to match_array([ restored_club.id, past.id ])
    expect(saved_ids).to eq([ first.id, removable.id, third.id, restored_membership.id ])
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(0)

    dialog.click_button save
    expect(page).to have_no_css(dialog_selector)
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(1)
    expect(reader.group_list_hidings.pluck(:group_id)).to eq([ removable.group_id ])
    expect(saved_ids).to eq(full_order.map(&:id))
    expect(removable.reload.position).to eq(2)
    expect(index_names).to eq(visible_order.map { |membership| membership.group.name } + [ past.name ])

    dialog = open_dialog
    expect(dialog).to have_css("[data-hidden-groups] #{row(removable)}")
    expect(current_membership_ids(dialog)).to eq(visible_order.map(&:id))
    expect(dialog).to have_button(save, disabled: true)
    restore(dialog, removable.group)
    expect(dialog).to have_css("#{row(removable)}[data-sortable]")
    expect(current_membership_ids(dialog)).to eq(full_order.map(&:id))

    dialog.click_button(save)
    expect(page).to have_no_css(dialog_selector)
    expect(page.evaluate_script("window.groupOrderRequests")).to eq(2)
    expect(reader.group_list_hidings.reload).to be_empty
    expect(saved_ids).to eq(full_order.map(&:id))
    expect(index_names).to eq(full_order.map { |membership| membership.group.name } + [ past.name ])
  end

  it "keeps the dialog open and shows the current server order when a stale save is rejected" do
    resize_viewport(390, 760)
    first, second, third = memberships
    visit groups_path
    dialog = open_dialog
    move(dialog, second, :up)
    third.destroy!

    dialog.click_button save
    expect(dialog).to have_css("[role='alert']", text: I18n.t("groups.membership_order.failed"))
    expect(dialog).to have_css("#{row(first)}:first-child")
    expect(dialog).to have_no_css(row(third))
    expect(dialog).to have_button(save, disabled: true)
    expect(saved_ids).to eq([ first.id, second.id ])
  end

  def resize_viewport(width, height)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height:, deviceScaleFactor: 1, mobile: false)
  end

  def open_dialog
    find("#my-groups-manage").click
    find(dialog_selector).tap { |dialog| expect(dialog).to have_css("[data-membership-id]") }
  end

  def viewport_listener_counts
    expression = <<~JS
      (() => {
        const { resize = [], scroll = [] } = getEventListeners(window.visualViewport)
        return [resize.length, scroll.length]
      })()
    JS
    page.driver.browser.execute_cdp("Runtime.evaluate", expression:, includeCommandLineAPI: true, returnByValue: true)
      .fetch("result").fetch("value")
  end

  def row(membership)
    "[data-membership-id='#{membership.id}']"
  end

  def move_label(membership, direction)
    I18n.t("groups.membership_order.move_#{direction}", name: membership.group.name)
  end

  def move(dialog, membership, direction)
    dialog.find(row(membership)).click_button(move_label(membership, direction), enable_aria_label: true)
  end

  def excluded_past_group
    group = Group.create!(group_admin: owner, name: "Former club", lifecycle_status: :active)
    group.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    reader.group_list_hidings.create!(group:)
    group
  end

  def exclude(dialog, group)
    dialog.click_button(I18n.t("groups.membership_order.hide_label", name: group.name), enable_aria_label: true)
  end

  def restore(dialog, group)
    dialog.click_button(I18n.t("groups.membership_order.restore_label", name: group.name), enable_aria_label: true)
  end

  def saved_ids
    reader.group_memberships.active.order(:position).ids
  end

  def current_membership_ids(dialog)
    dialog.all("[data-group-membership-sort-target='list'] > [data-membership-id]")
      .map { |card| card["data-membership-id"].to_i }
  end

  def index_names
    page.all("#my-groups-list [data-group-grid] h3 a", visible: :all).map { |link| link.text(:all) }
  end

  def track_order_requests
    page.execute_script(<<~JS)
      window.groupOrderRequests = 0
      document.addEventListener("turbo:before-fetch-request", event => {
        if (event.target instanceof HTMLFormElement && event.detail.url.pathname.startsWith("#{groups_membership_order_path}")) {
          window.groupOrderRequests += 1
        }
      })
    JS
  end
end
