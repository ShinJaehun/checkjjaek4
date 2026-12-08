require "rails_helper"

RSpec.describe "Mobile profile and library layout", type: :system do
  include Warden::Test::Helpers

  let(:reader) do
    User.create!(name: "ReaderWithAnUnbrokenProfileName" * 3, email: "mobile-layout-reader@example.com", password: "password123!")
  end

  before do |example|
    driven_by :selenium, using: :headless_chrome, screen_size: [ 390, 700 ] do |options|
      if example.metadata[:desktop_mouse]
        # Headless Chrome reports no native pointer even when Selenium sends mouse events.
        options.add_argument("--blink-settings=primaryPointerType=4,availablePointerTypes=4,primaryHoverType=2,availableHoverTypes=2")
      end
    end
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 640, deviceScaleFactor: 1, mobile: false)
    login_as reader, scope: :user
  end

  after do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    Warden.test_reset!
  end

  it "wraps a long profile name inside the card beside the avatar" do
    visit user_path(reader)

    name = find("#profile-header h1", exact_text: reader.name)
    expect(name.evaluate_script(<<~JS)).to be(true)
      (() => {
        const card = this.closest('#profile-header')
        const avatar = card.querySelector('img').getBoundingClientRect()
        const heading = this.getBoundingClientRect()
        return heading.left >= avatar.right && heading.right <= card.getBoundingClientRect().right &&
          this.scrollWidth <= this.clientWidth && this.clientHeight > parseFloat(getComputedStyle(this).lineHeight)
      })()
    JS
  end

  it "keeps long bibliographic values readable beside the cover" do
    book = Book.create!(title: "Mobile bibliography", authors_text: "LongAuthorName" * 5, publisher: "LongPublisherName" * 5)
    reader.bookshelf_entries.create!(book:)
    visit book_path(book)

    title = find("main h1", exact_text: book.title)
    expect(title.evaluate_script(<<~JS)).to be(true)
      (() => {
        const card = this.closest('section')
        const bounds = card.getBoundingClientRect()
        const cover = card.firstElementChild.firstElementChild.getBoundingClientRect()
        return this.getBoundingClientRect().left > cover.right && Array.from(card.querySelectorAll('dd')).every(value => {
          const box = value.getBoundingClientRect()
          const label = value.previousElementSibling.getBoundingClientRect()
          return box.width >= 100 && box.left > label.right && box.right <= bounds.right && value.scrollWidth <= value.clientWidth
        })
      })()
    JS
  end

  it "scrolls the bookshelf editor in a short viewport and restores the page on close" do
    reader.bookshelves.create!(name: "Shelf before")
    shelf = reader.bookshelves.create!(name: "Mobile shelf")
    reader.bookshelves.create!(name: "Shelf after")
    12.times do |index|
      reader.bookshelf_entries.create!(bookshelf: shelf, book: Book.create!(title: "Mobile shelf book #{index}"))
    end
    visit user_library_path(reader, bookshelf_id: shelf.id)

    menu = find("[data-library-bookshelf-management] summary")
    dialog_selector = "#library-bookshelf-management-dialog[open]"
    close = I18n.t("bookshelves.actions.close")
    menu.click
    click_button I18n.t("bookshelves.actions.new")
    dialog = find(dialog_selector)
    expect(dialog).to have_css("h2[id='#{dialog['aria-labelledby']}']", exact_text: I18n.t("bookshelves.form.title"))
    dialog.fill_in I18n.t("bookshelves.form.name"), with: "Unsubmitted new shelf"
    dialog.click_button(close, enable_aria_label: true)
    expect(page).to have_no_css(dialog_selector)
    expect(menu).to match_css(":focus")

    edit = find_button(I18n.t("bookshelves.form.edit_title"))
    page.execute_script("arguments[0].scrollIntoView({ block: 'start', behavior: 'instant' })", edit)
    scroll_y = page.evaluate_script("window.scrollY")
    expect(scroll_y).to be > 0
    edit.click

    dialog = find(dialog_selector)
    expect(dialog).to have_css("h2[id='#{dialog['aria-labelledby']}']", exact_text: I18n.t("bookshelves.form.edit_dialog_title"))
    expect(dialog.find_button(close, enable_aria_label: true)).to match_css(":focus")
    expect(page.evaluate_script("document.body.style.top")).to eq("#{-scroll_y}px")
    expect(dialog).to have_no_button(I18n.t("bookshelves.actions.move_up"), enable_aria_label: true)
    expect(dialog).to have_no_button(I18n.t("bookshelves.actions.move_down"), enable_aria_label: true)
    expect(dialog).to have_text(I18n.t("bookshelves.alerts.not_empty"))

    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 320, height: 300, deviceScaleFactor: 1, mobile: false)
    expect(dialog).to match_css('[style*="--bookshelf-modal-height: 300px"]')
    expect(dialog.evaluate_script(<<~JS)).to be(true)
      (() => {
        const panel = this.querySelector('section')
        return this.getBoundingClientRect().height === window.visualViewport.height && panel.scrollHeight > panel.clientHeight
      })()
    JS
    save = dialog.find_button(I18n.t("bookshelves.actions.update"))
    page.execute_script("arguments[0].scrollIntoView({ block: 'nearest', behavior: 'instant' })", save)
    expect(save.evaluate_script("this.getBoundingClientRect().bottom <= window.visualViewport.height")).to be(true)
    expect(dialog.evaluate_script("this.querySelector('section').scrollTop")).to be > 0
    expect(page.evaluate_script("window.scrollY")).to eq(0)

    name = I18n.t("bookshelves.form.name")
    dialog.fill_in name, with: "Unsaved shelf name"
    page.driver.browser.action.send_keys(:escape).perform
    expect(page).to have_no_css(dialog_selector)
    expect(edit).to match_css(":focus")
    expect(page.evaluate_script("window.scrollY")).to be_within(1).of(scroll_y)
    expect(page.evaluate_script("document.body.style.position")).to eq("")

    edit.click
    dialog = find(dialog_selector)
    expect(dialog).to have_field(name, with: shelf.name)
    page.driver.browser.action.send_keys(:escape).perform
    expect(page).to have_no_css(dialog_selector)
    expect(edit).to match_css(":focus")
  end

  it "discards unsaved bookshelf settings on every close path and saves submitted settings" do
    shelf = reader.bookshelves.create!(name: "Middle shelf", visibility: :public, color_key: "stone")
    other_shelf = reader.bookshelves.create!(name: "Existing shelf")
    visit user_library_path(reader, bookshelf_id: shelf.id)

    edit = I18n.t("bookshelves.form.edit_title")
    dialog_selector = "#library-bookshelf-management-dialog[open]"
    name = I18n.t("bookshelves.form.name")
    save = I18n.t("bookshelves.actions.update")
    close = I18n.t("bookshelves.actions.close")

    click_button edit
    dialog = find(dialog_selector)
    close_actions = [
      ->(dialog) { dialog.click_button(close, enable_aria_label: true) },
      ->(_dialog) { page.driver.browser.action.send_keys(:escape).perform },
      ->(_dialog) { page.driver.browser.action.move_to_location(4, 4).click.perform }
    ]
    close_actions.each do |close_dialog|
      dialog.fill_in name, with: "Unsaved shelf"
      dialog.choose "bookshelf_edit_visibility_private", allow_label_click: true
      dialog.choose "bookshelf_edit_color_key_red", allow_label_click: true
      close_dialog.call(dialog)
      expect(page).to have_no_css(dialog_selector)

      click_button edit
      dialog = find(dialog_selector)
      expect(dialog).to have_field(name, with: shelf.name)
      expect(dialog).to have_checked_field("bookshelf_edit_visibility_public", visible: :all)
      expect(dialog).to have_checked_field("bookshelf_edit_color_key_stone", visible: :all)
    end

    dialog.fill_in name, with: other_shelf.name
    dialog.choose "bookshelf_edit_visibility_private", allow_label_click: true
    dialog.choose "bookshelf_edit_color_key_red", allow_label_click: true
    dialog.click_button(save)
    errors = '[data-bookshelf-management-modal-target="editErrors"]'
    expect(page).to have_css("#{dialog_selector} #{errors}")
    dialog = find(dialog_selector)
    expect(dialog).to have_field(name, with: other_shelf.name)
    dialog.click_button(close, enable_aria_label: true)
    expect(page).to have_no_css(dialog_selector)

    click_button edit
    dialog = find(dialog_selector)
    expect(dialog).to have_no_css(errors)
    expect(dialog).to have_field(name, with: shelf.name)
    expect(dialog).to have_checked_field("bookshelf_edit_visibility_public", visible: :all)
    expect(dialog).to have_checked_field("bookshelf_edit_color_key_stone", visible: :all)

    dialog.fill_in name, with: "Updated shelf"
    dialog.click_button(save)
    expect(page).to have_text(I18n.t("bookshelves.notices.updated", bookshelf_name: "Updated shelf"))
    expect(shelf.reload.name).to eq("Updated shelf")
  end

  it "batches mobile button moves, discards unsubmitted changes and keeps the default bookshelf first" do
    fixed = reader.default_bookshelf
    first = reader.bookshelves.create!(name: "First shelf")
    long = reader.bookshelves.create!(name: "LongUnbrokenBookshelfName" * 8, visibility: :book_friends, color_key: "green")
    last = reader.bookshelves.create!(name: "Last shelf")
    path = user_library_path(reader, bookshelf_id: first.id, sort: "title")
    visit path
    track_bookshelf_order_requests

    title = I18n.t("bookshelves.order.title")
    up = I18n.t("bookshelves.actions.move_up")
    down = I18n.t("bookshelves.actions.move_down")
    save = I18n.t("bookshelves.order.save")
    close = I18n.t("bookshelves.actions.close")
    menu = find("[data-library-bookshelf-management] summary")
    menu.click
    within("[data-library-bookshelf-management]") do
      expect(page).to have_link(I18n.t("users.library.transfer.organize"))
      expect(page).to have_no_link(I18n.t("users.library.transfer.title"))
      click_button title
    end

    selector = "#library-bookshelf-order-dialog[open]"
    dialog = find(selector)
    expect(dialog).to have_css("h2[id='#{dialog['aria-labelledby']}']", exact_text: title)
    fixed_row = dialog.find("li[data-bookshelf-order-row='#{fixed.id}']:first-child")
    expect(fixed_row.text.squish).to eq("#{fixed.name} #{I18n.t("bookshelves.visibility.#{fixed.visibility}")}")
    expect(fixed_row).to have_no_button
    expect(dialog.find("[data-bookshelf-order-row='#{first.id}']")).to have_button(up, disabled: true, enable_aria_label: true)
    expect(dialog.find("[data-bookshelf-order-row='#{last.id}']")).to have_button(down, disabled: true, enable_aria_label: true)
    row = "[data-bookshelf-order-row='#{long.id}']"
    expect(dialog.find(row).evaluate_script(<<~JS)).to be(true)
      (() => {
        const name = this.querySelector('[id^="order_name_"]')
        const nameBounds = name.getBoundingClientRect()
        const badge = this.querySelector('[data-bookshelf-visibility]').getBoundingClientRect()
        const color = name.parentElement.previousElementSibling.getBoundingClientRect()
        const [up, down] = Array.from(this.querySelectorAll('button'), button => button.getBoundingClientRect())
        return getComputedStyle(this).cursor !== 'grab' && getComputedStyle(this.lastElementChild).opacity === '1' &&
          name.scrollWidth <= name.clientWidth && this.scrollWidth <= this.clientWidth && nameBounds.right <= up.left &&
          color.width === 12 && color.height === 12 && color.right < nameBounds.left &&
          badge.top >= nameBounds.bottom && badge.right <= up.left &&
          up.width >= 44 && up.height >= 44 && down.width >= 44 && down.height >= 44 &&
          up.top === down.top && up.right < down.left && down.right <= this.getBoundingClientRect().right
      })()
    JS

    expect(dialog).to have_button(save, disabled: true)
    dialog.find(row).click_button(up, enable_aria_label: true)
    expect(dialog).to have_css("li#{row}:nth-child(2)")
    expect(dialog).to have_button(save, disabled: false)
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, first.id, long.id, last.id ])

    dialog.find(row).click_button(down, enable_aria_label: true)
    expect(dialog).to have_css("li#{row}:nth-child(3)")
    expect(dialog).to have_button(save, disabled: true)

    close_actions = [
      ->(dialog) { dialog.click_button(close, enable_aria_label: true) },
      ->(_dialog) { page.driver.browser.action.send_keys(:escape).perform },
      ->(_dialog) { page.driver.browser.action.move_to_location(4, 4).click.perform }
    ]
    close_actions.each do |close_dialog|
      dialog.find(row).click_button(up, enable_aria_label: true)
      close_dialog.call(dialog)
      expect(page).to have_no_css(selector)
      expect(menu).to match_css(":focus")
      menu.click
      click_button title
      dialog = find(selector)
      expect(dialog).to have_css("li#{row}:nth-child(3)")
      expect(dialog).to have_button(save, disabled: true)
    end

    dialog.find(row).click_button(up, enable_aria_label: true)
    expect(page.evaluate_script("window.bookshelfOrderRequests")).to eq(0)
    dialog.click_button(save)
    expect(page).to have_no_css(selector)
    expect(menu).to match_css(":focus")
    expect(page.evaluate_script("window.bookshelfOrderRequests")).to eq(1)
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, long.id, first.id, last.id ])
    expect(page).to have_current_path(path)
    expect(page).to have_css("#library-selected-bookshelf-title", exact_text: first.name)

    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1024, height: 760, deviceScaleFactor: 1, mobile: false)
    menu.click
    within("[data-library-bookshelf-management]") do
      expect(page).to have_link(I18n.t("users.library.transfer.title"))
      expect(page).to have_link(I18n.t("users.library.transfer.organize"))
      click_button title
    end
    dialog = find(selector)
    expect(dialog).to have_css("li#{row}:nth-child(2)")
    dialog.click_button(close, enable_aria_label: true)
    expect(page).to have_no_css(selector)
    expect(menu).to match_css(":focus")
  end

  it "applies desktop drag and keyboard moves in one save", :desktop_mouse do
    fixed = reader.default_bookshelf
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    last = reader.bookshelves.create!(name: "Last shelf")
    path = user_library_path(reader, bookshelf_id: second.id, sort: "title")
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1024, height: 760, deviceScaleFactor: 1, mobile: false)
    visit path
    expect(page.evaluate_script("matchMedia('(pointer: fine) and (hover: hover) and (not (any-pointer: coarse))').matches")).to be(true)
    track_bookshelf_order_requests

    find("[data-library-bookshelf-management] summary").click
    click_button I18n.t("bookshelves.order.title")
    dialog = find("#library-bookshelf-order-dialog[open]")
    fixed_row = "li[data-bookshelf-order-row='#{fixed.id}']"
    first_row = "li[data-bookshelf-order-row='#{first.id}']"
    second_row = "li[data-bookshelf-order-row='#{second.id}']"
    last_row = dialog.find("li[data-bookshelf-order-row='#{last.id}']")
    fixed_item = dialog.find(fixed_row)
    expect(fixed_item).not_to match_css("[data-bookshelf-order-movable]")
    expect(fixed_item.evaluate_script("getComputedStyle(this).cursor")).not_to eq("grab")
    card = dialog.find("[data-bookshelf-order-drag-ready] #{first_row}")
    name = card.find("[id^='order_name_']")
    browser.action.move_to(name.native).perform
    expect(dialog).to have_css("[data-bookshelf-order-drag-ready][data-order-mouse-input] #{first_row}")
    expect(card.evaluate_script("getComputedStyle(this).cursor")).to eq("grab")
    expect(card.evaluate_script("getComputedStyle(this).userSelect")).to eq("none")
    expect(card.evaluate_script("getComputedStyle(this.lastElementChild).opacity")).to eq("0")
    page.execute_script("arguments[0].dispatchEvent(new PointerEvent('pointerover', { bubbles: true, pointerType: 'pen' }))", name)
    expect(card.evaluate_script("getComputedStyle(this.lastElementChild).opacity")).to eq("1")
    expect(card.evaluate_script("getComputedStyle(this.lastElementChild).pointerEvents")).to eq("auto")
    expect(card.evaluate_script("getComputedStyle(this).cursor")).not_to eq("grab")

    browser.action.click_and_hold(name.native).move_by(8, 0)
           .move_to(last_row.native, 0, last_row.native.rect.height / 3).pause(duration: 0.25).release.perform

    expect(dialog).to have_css("#{first_row}:nth-child(4)")
    expect(page.evaluate_script("window.getSelection().toString()")).to eq("")
    expect(dialog).to have_no_css("#library-bookshelf-order-list[aria-busy='true']")
    expect(dialog).to have_css("#{fixed_row}:first-child")
    expect(dialog).to have_button(I18n.t("bookshelves.order.save"), disabled: false)
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, first.id, second.id, last.id ])
    expect(page.evaluate_script("window.bookshelfOrderRequests")).to eq(0)
    expect(page).to have_current_path(path)

    dialog.find_button(I18n.t("bookshelves.actions.close"), enable_aria_label: true).send_keys(:tab)
    keyboard_button = dialog.find(second_row).find_button(I18n.t("bookshelves.actions.move_down"), enable_aria_label: true)
    expect(keyboard_button).to match_css(":focus")
    expect(dialog.find(second_row).evaluate_script("getComputedStyle(this.lastElementChild).opacity")).to eq("1")
    keyboard_button.send_keys(:enter)
    expect(dialog).to have_css("#{second_row}:nth-child(3)")
    expect(page.evaluate_script("window.bookshelfOrderRequests")).to eq(0)
    dialog.click_button(I18n.t("bookshelves.order.save"))
    expect(page).to have_no_css("#library-bookshelf-order-dialog[open]")
    expect(page.evaluate_script("window.bookshelfOrderRequests")).to eq(1)
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, last.id, second.id, first.id ])
    expect(page).to have_current_path(path)
    expect(page).to have_css("#library-selected-bookshelf-title", exact_text: second.name)
  end

  it "keeps bookshelf buttons available on a wide touch screen when a mouse is also used" do
    fixed = reader.default_bookshelf
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1024, height: 760, deviceScaleFactor: 1, mobile: false)
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true, maxTouchPoints: 1)
    visit user_library_path(reader, bookshelf_id: first.id)

    dialog = open_bookshelf_order_dialog
    card = dialog.find("[data-bookshelf-order-drag-ready] [data-bookshelf-order-row='#{first.id}']")
    moves = card.find(".order-modal-moves")
    expect(page.evaluate_script("matchMedia('(min-width: 768px) and (any-pointer: coarse)').matches")).to be(true)
    expect(moves.evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    heading = card.find("[id^='order_name_']")
    page.execute_script("arguments[0].dispatchEvent(new PointerEvent('pointerover', { bubbles: true, pointerType: 'mouse' }))", heading)
    expect(card.evaluate_script("getComputedStyle(this).cursor")).to eq("grab")
    expect(moves.evaluate_script("getComputedStyle(this).pointerEvents")).to eq("auto")
    expect(moves.evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    moves.click_button(I18n.t("bookshelves.actions.move_down"), enable_aria_label: true)
    dialog.click_button(I18n.t("bookshelves.order.save"))
    expect(page).to have_no_css("#library-bookshelf-order-dialog[open]")
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, second.id, first.id ])
  ensure
    browser&.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
  end

  it "orders and saves bookshelves with the buttons when SortableJS cannot load" do
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 1024, height: 760, deviceScaleFactor: 1, mobile: false)
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.setBlockedURLs", urls: [ "*sortablejs*" ])
    visit user_library_path(reader, bookshelf_id: first.id)

    dialog = open_bookshelf_order_dialog
    expect(page.evaluate_async_script("import('sortablejs').then(() => arguments[0](false), () => arguments[0](true))")).to be(true)
    card = dialog.find("[data-bookshelf-order-row='#{first.id}']")
    browser.action.move_to(card.find("[id^='order_name_']").native).perform
    expect(dialog).to have_no_css("[data-bookshelf-order-drag-ready]")
    expect(card.evaluate_script("getComputedStyle(this).cursor")).not_to eq("grab")
    expect(card.find(".order-modal-moves").evaluate_script("getComputedStyle(this).opacity")).to eq("1")

    card.click_button(I18n.t("bookshelves.actions.move_down"), enable_aria_label: true)
    dialog.click_button(I18n.t("bookshelves.order.save"))
    expect(page).to have_no_css("#library-bookshelf-order-dialog[open]")
    expect(reader.bookshelves.where(is_default: false).default_first.pluck(:id)).to eq([ second.id, first.id ])
  ensure
    browser&.execute_cdp("Network.setBlockedURLs", urls: [])
  end

  it "keeps the dialog open with the current order after a stale save" do
    fixed = reader.default_bookshelf
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    last = reader.bookshelves.create!(name: "Last shelf")
    visit user_library_path(reader, bookshelf_id: first.id)

    find("[data-library-bookshelf-management] summary").click
    click_button I18n.t("bookshelves.order.title")
    selector = "#library-bookshelf-order-dialog[open]"
    dialog = find(selector)
    down = I18n.t("bookshelves.actions.move_down")
    save = I18n.t("bookshelves.order.save")
    dialog.find("[data-bookshelf-order-row='#{first.id}']").click_button(down, enable_aria_label: true)

    Bookshelf.reorder_for!(user: reader, ordered_ids: [ last.id, first.id, second.id ], previous_ids: [ first.id, second.id, last.id ])
    dialog.click_button(save)

    expect(dialog).to have_text(I18n.t("bookshelves.alerts.order_failed"))
    order = dialog.all("[data-bookshelf-order-row]").map { |row| row["data-bookshelf-order-row"].to_i }
    expect(order).to eq([ fixed.id, last.id, first.id, second.id ])
    expect(dialog).to have_button(save, disabled: true)

    dialog.find("[data-bookshelf-order-row='#{last.id}']").click_button(down, enable_aria_label: true)
    dialog.click_button(save)
    expect(page).to have_no_css(selector)
    expect(reader.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, first.id, last.id, second.id ])
  end

  it "hides the unverified order after a connection failure and reloads the saved order" do
    fixed = reader.default_bookshelf
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    visit user_library_path(reader, bookshelf_id: first.id)

    menu = "[data-library-bookshelf-management] summary"
    title = I18n.t("bookshelves.order.title")
    selector = "#library-bookshelf-order-dialog[open]"
    find(menu).click
    click_button title
    dialog = find(selector)
    dialog.find("[data-bookshelf-order-row='#{first.id}']").click_button(I18n.t("bookshelves.actions.move_down"), enable_aria_label: true)
    page.execute_script("window.fetch = () => Promise.reject(new TypeError('Offline'))")
    dialog.click_button(I18n.t("bookshelves.order.save"))

    expect(dialog).to have_text(I18n.t("bookshelves.order.refresh_needed"))
    expect(dialog).to have_no_css("[data-bookshelf-order-row]")
    dialog.click_link(I18n.t("bookshelves.order.reload"))
    expect(page).to have_no_css(selector)
    find(menu).click
    click_button title
    order = find(selector).all("[data-bookshelf-order-row]").map { |row| row["data-bookshelf-order-row"].to_i }
    expect(order).to eq([ fixed.id, first.id, second.id ])
    expect(order).to eq(reader.bookshelves.default_first.pluck(:id))
  end

  it "places settings to the right of sort and edits the selected shelf on mobile and desktop" do
    first = reader.bookshelves.create!(name: "First shelf")
    second = reader.bookshelves.create!(name: "Second shelf")
    visit user_library_path(reader, bookshelf_id: first.id)

    settings = I18n.t("bookshelves.form.edit_title")
    open_dialog = "#library-bookshelf-management-dialog[open]"
    name = I18n.t("bookshelves.form.name")
    click_button settings
    expect(find(open_dialog)).to have_field(name, with: first.name)
    page.driver.browser.action.send_keys(:escape).perform
    expect(page).to have_no_css(open_dialog)

    within("[data-library-mobile-bookshelf-picker]") do
      find("summary").click
      click_link second.name
    end
    expect(page).to have_css("#library-selected-bookshelf-title", exact_text: second.name)

    settings_button = find_button(settings, exact: true)
    [ 320, 360, 390, 430, 1024 ].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width:, height: 640, deviceScaleFactor: 1, mobile: false)
      expect(settings_button.evaluate_script(<<~JS)).to be(true), "Sort and settings buttons do not fit at #{width}px"
        (() => {
          const header = this.closest('header')
          const sort = this.previousElementSibling.getBoundingClientRect()
          const settings = this.getBoundingClientRect()
          return settings.height >= 44 && sort.right < settings.left && sort.top === settings.top &&
            settings.right <= header.getBoundingClientRect().right && header.scrollWidth <= header.clientWidth
        })()
      JS
    end

    settings_button.click
    expect(find(open_dialog)).to have_field(name, with: second.name)
  end

  def open_bookshelf_order_dialog
    find("[data-library-bookshelf-management] summary").click
    click_button I18n.t("bookshelves.order.title")
    find("#library-bookshelf-order-dialog[open]")
  end

  def track_bookshelf_order_requests
    page.execute_script(<<~JS)
      window.bookshelfOrderRequests = 0
      document.addEventListener('turbo:before-fetch-request', event => {
        if (event.detail.url.pathname === '#{reorder_bookshelves_path}') window.bookshelfOrderRequests += 1
      })
    JS
  end
end
