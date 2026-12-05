require "rails_helper"

RSpec.describe "Libraries", type: :request do
  let!(:viewer) { User.create!(name: "Library Viewer", email: "library-viewer@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:owner) { User.create!(name: "Library Owner", email: "library-owner@example.com", password: "password123!", password_confirmation: "password123!") }

  describe "GET /users/:user_id/library" do
    it "redirects guests to sign in" do
      get user_library_path(owner)

      expect(response).to redirect_to(new_user_session_path)
    end

    it "shows the owner's accessible bookshelf tabs and entries" do
      BookFriendship.create!(requester: viewer, addressee: owner, status: :accepted)
      bookshelf = owner.bookshelves.create!(name: "LIBRARY_PUBLIC_SHELF", visibility: :public)
      create_bookshelf_entry(user: owner, bookshelf: bookshelf, book_title: "LIBRARY_PUBLIC_BOOK")
      sign_in viewer

      get user_library_path(owner, bookshelf_id: bookshelf.id)

      expect(response.body).to include(I18n.t("users.library.title_with_name", name: owner.name))
      expect(response.body).to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.library.title"))
      expect(response.body).to include("LIBRARY_PUBLIC_SHELF")
      expect(response.body).to include("LIBRARY_PUBLIC_BOOK")
    end

    it "shows the user's own library" do
      bookshelf = viewer.bookshelves.create!(name: "SELF_LIBRARY_PRIVATE_SHELF", visibility: :private)
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "SELF_LIBRARY_PRIVATE_BOOK")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: bookshelf.id)

      expect(response.body).to include(I18n.t("users.library.title_with_name", name: viewer.name))
      expect(response.body).to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.library.title"))
      expect(response.body).not_to include(I18n.t("users.library.book_friend_read_only_notice"))
      expect(response.body).to include("SELF_LIBRARY_PRIVATE_SHELF")
      expect(response.body).to include("SELF_LIBRARY_PRIVATE_BOOK")
    end

    it "shows an accepted book friend's library" do
      BookFriendship.create!(requester: viewer, addressee: owner, status: :accepted)
      bookshelf = owner.bookshelves.create!(name: "FRIEND_LIBRARY_PUBLIC_SHELF", visibility: :public)
      create_bookshelf_entry(user: owner, bookshelf: bookshelf, book_title: "FRIEND_LIBRARY_PUBLIC_BOOK")
      sign_in viewer

      get user_library_path(owner, bookshelf_id: bookshelf.id)

      expect(response.body).to include(I18n.t("users.library.title_with_name", name: owner.name))
      expect(response.body).to include(%(aria-label="#{I18n.t("users.profile.bookshelf_tabs")}"))
      expect(response.body).not_to include(I18n.t("users.library.title"))
      expect(response.body).to include(I18n.t("users.library.book_friend_read_only_notice"))
      expect(response.body).to include("FRIEND_LIBRARY_PUBLIC_SHELF")
      expect(response.body).to include("FRIEND_LIBRARY_PUBLIC_BOOK")
    end

    it "shows public and book-friends shelves but not private shelves to accepted book friends" do
      BookFriendship.create!(requester: viewer, addressee: owner, status: :accepted)
      public_shelf = owner.bookshelves.create!(name: "LIBRARY_PUBLIC_VISIBLE", visibility: :public)
      friend_shelf = owner.bookshelves.create!(name: "LIBRARY_FRIEND_VISIBLE", visibility: :book_friends)
      private_shelf = owner.bookshelves.create!(name: "LIBRARY_PRIVATE_HIDDEN", visibility: :private)
      sign_in viewer

      get user_library_path(owner, bookshelf_id: public_shelf.id)

      expect(response.body).to include(public_shelf.name)
      expect(response.body).to include(friend_shelf.name)
      expect(response.body).not_to include(private_shelf.name)
    end

    it "hides private shelves and books from a global admin book friend in the library and profile" do
      viewer.update!(global_admin: true)
      BookFriendship.create!(requester: viewer, addressee: owner, status: :accepted)
      public_shelf = owner.bookshelves.create!(name: "ADMIN_FRIEND_PUBLIC_SHELF", visibility: :public)
      friend_shelf = owner.bookshelves.create!(name: "ADMIN_FRIEND_SHARED_SHELF", visibility: :book_friends)
      private_shelf = owner.bookshelves.create!(name: "ADMIN_FRIEND_PRIVATE_SHELF", visibility: :private)
      create_bookshelf_entry(user: owner, bookshelf: public_shelf, book_title: "ADMIN_FRIEND_PUBLIC_BOOK")
      create_bookshelf_entry(user: owner, bookshelf: friend_shelf, book_title: "ADMIN_FRIEND_SHARED_BOOK")
      create_bookshelf_entry(user: owner, bookshelf: private_shelf, book_title: "ADMIN_FRIEND_PRIVATE_BOOK")
      sign_in viewer

      [ public_shelf, friend_shelf, private_shelf ].each do |shelf|
        get user_library_path(owner, bookshelf_id: shelf.id)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include(public_shelf.name, friend_shelf.name)
        expect(response.body).not_to include(private_shelf.name, "ADMIN_FRIEND_PRIVATE_BOOK")
      end

      get user_library_path(owner, bookshelf_id: public_shelf.id)
      expect(response.body).to include("ADMIN_FRIEND_PUBLIC_BOOK")
      get user_library_path(owner, bookshelf_id: friend_shelf.id)
      expect(response.body).to include("ADMIN_FRIEND_SHARED_BOOK")

      get user_path(owner)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("ADMIN_FRIEND_PUBLIC_BOOK", "ADMIN_FRIEND_SHARED_BOOK")
      expect(response.body).not_to include("ADMIN_FRIEND_PRIVATE_BOOK")
    end

    it "denies a global admin full library and transfer access without book friendship" do
      global_admin = User.create!(name: "Global admin", email: "library-global-admin@example.com", password: "password123!", global_admin: true)
      public_shelf = owner.bookshelves.create!(name: "ADMIN_PUBLIC_SHELF", visibility: :public)
      friend_shelf = owner.bookshelves.create!(name: "ADMIN_FRIEND_SHELF", visibility: :book_friends)
      private_shelf = owner.bookshelves.create!(name: "ADMIN_PRIVATE_SHELF", visibility: :private)
      shelves_and_books = {
        public_shelf => "ADMIN_PUBLIC_BOOK",
        friend_shelf => "ADMIN_FRIEND_BOOK",
        private_shelf => "ADMIN_PRIVATE_BOOK"
      }
      shelves_and_books.each { |shelf, title| create_bookshelf_entry(user: owner, bookshelf: shelf, book_title: title) }
      sign_in global_admin

      shelves_and_books.each do |shelf, title|
        get user_library_path(owner, bookshelf_id: shelf.id)

        expect(response).to redirect_to(user_path(owner))
        expect(response.body).not_to include(title)
      end

      get transfer_user_library_path(owner)
      expect(response).to redirect_to(user_path(owner))
    end

    it "redirects strangers to the profile" do
      sign_in viewer

      get user_library_path(owner)

      expect(response).to redirect_to(user_path(owner))
    end

    it "redirects follow-only users to the profile" do
      viewer.active_follows.create!(followee: owner)
      sign_in viewer

      get user_library_path(owner)

      expect(response).to redirect_to(user_path(owner))
    end

    it "still allows follow-only users to see public books on the profile" do
      bookshelf = owner.default_bookshelf
      create_bookshelf_entry(user: owner, bookshelf: bookshelf, book_title: "FOLLOW_PROFILE_PUBLIC_BOOK")
      viewer.active_follows.create!(followee: owner)
      sign_in viewer

      get user_library_path(owner, bookshelf_id: bookshelf.id)
      follow_redirect!

      expect(response.body).to include("FOLLOW_PROFILE_PUBLIC_BOOK")
    end

    it "keeps library path in bookshelf tab and sort links" do
      first = viewer.bookshelves.create!(name: "LIBRARY_FIRST")
      second = viewer.bookshelves.create!(name: "LIBRARY_SECOND")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: first.id, sort: "title")

      document = Nokogiri::HTML(response.body)
      second_tab = document.css('[data-horizontal-scroll-target="scroller"] a').find { |link| link.text.include?(second.name) }
      sort_form = document.at_css(%(form[action="#{user_library_path(viewer)}"]))

      expect(second_tab["href"]).to eq(user_library_path(viewer, bookshelf_id: second.id, sort: "title"))
      expect(sort_form).to be_present
    end

    it "renders a colored mobile bookshelf picker without move controls" do
      first = viewer.bookshelves.create!(name: "MOBILE_SELECT_FIRST", color_key: "blue")
      second = viewer.bookshelves.create!(name: "MOBILE_SELECT_SECOND", color_key: "red")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: first.id, sort: "title")

      document = Nokogiri::HTML(response.body)
      picker = document.at_css("details[data-library-mobile-bookshelf-picker]")
      summary = picker.at_css("summary")

      expect(summary.text.squish).to eq("#{first.name} (0)")
      expect(summary["class"].split).to include("border-blue-200", "bg-blue-50")
      expect(picker.at_css('a[aria-current="page"]')["href"]).to eq(user_library_path(viewer, bookshelf_id: first.id, sort: "title"))
      second_link = picker.at_css(%(a[href="#{user_library_path(viewer, bookshelf_id: second.id, sort: "title")}"]))
      expect(second_link["class"].split).to include("border-red-200", "bg-red-50")
      expect(second_link.at_css('span.bg-red-600[aria-hidden="true"]')).to be_present
      expect(document.at_css(%(form[action="#{bulk_move_bookshelf_entries_path}"]))).to be_nil
      expect(document.at_css(%([data-bookshelf-transfer-target="selectionModeButton"]))).to be_nil
    end

    it "connects the single new bookshelf menu item to the existing create modal" do
      sign_in viewer

      get user_library_path(viewer)

      document = Nokogiri::HTML(response.body)
      controllers = document.css('[data-controller~="bookshelf-management-modal"]')
      expect(controllers.size).to eq(1)
      controller = controllers.first
      create_buttons = controller.css('button[data-action="bookshelf-management-modal#openCreate"]')
      expect(create_buttons.size).to eq(1)
      create_button = controller.at_css('[data-library-bookshelf-management] button[aria-controls="library-bookshelf-management-dialog"][data-action="bookshelf-management-modal#openCreate"]')
      expect(create_button.text.squish).to eq(I18n.t("bookshelves.actions.new"))
      expect(controller.css('[data-bookshelf-management-modal-target="modal"]').size).to eq(1)
      expect(controller.css('button[data-action="bookshelf-management-modal#openEdit"]')).to be_empty
      expect(controller.at_css('[data-library-bookshelf-management] button[data-action="bookshelf-management-modal#openOrder"]')["aria-controls"]).to eq("library-bookshelf-order-dialog")
      order_dialog = controller.at_css("#library-bookshelf-order-dialog")
      expect(order_dialog.at_css("li:first-child")["data-bookshelf-order-row"]).to eq(viewer.default_bookshelf.id.to_s)
      expect(order_dialog.at_css("li:first-child button")).to be_nil
      form = controller.at_css(%([data-bookshelf-management-modal-target="createPanel"] form[action="#{bookshelves_path}"]))
      expect(form).to be_present
      expect(form.at_css('input[name="return_to"][value="library"]')).to be_present
      visibility_radios = form.css('input[type="radio"][name="bookshelf[visibility]"]')
      expect(visibility_radios.map { |radio| radio["value"] }).to eq(%w[public book_friends private])
      expect(visibility_radios.select { |radio| radio.has_attribute?("checked") }.map { |radio| radio["value"] }).to eq([ "public" ])
    end

    it "renders desktop scroll controls hidden until overflow is measured" do
      sign_in viewer

      get user_library_path(viewer)

      controller = Nokogiri::HTML(response.body).at_css('[data-controller="horizontal-scroll"]')
      expect(controller["class"].split).to include("hidden", "md:flex")
      { "previous" => "scrollLeft", "next" => "scrollRight" }.each do |target, action|
        button = controller.at_css(%(button[data-horizontal-scroll-target="#{target}"]))
        expect(button["class"].split).to include("hidden")
        expect(button.has_attribute?("disabled")).to be(true)
        expect(button["data-action"]).to eq("horizontal-scroll##{action}")
      end
      expect(controller.at_css('[data-horizontal-scroll-target="scroller"]')["data-action"]).to eq("scroll->horizontal-scroll#updateControls")
    end

    it "renders covers as direct sortable entries and links to the book from the information dialog" do
      bookshelf = viewer.bookshelves.create!(name: "LIBRARY_SHELF")
      entry = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "LIBRARY_SHELF_BOOK")
      sign_in viewer

      library_path = user_library_path(viewer, bookshelf_id: bookshelf.id)
      get library_path

      document = Nokogiri::HTML(response.body)
      card = document.at_css(%([data-bookshelf-entries-sort-target="list"] > article[data-bookshelf-entry-id="#{entry.id}"]))
      cover = card.at_css("button[data-bookshelf-cover]")
      dialog = card.at_css("dialog")
      move_form = document.at_css(%(form[action="#{move_bookshelf_entry_path(entry)}"]))

      expect(card.has_attribute?("data-bookshelf-entries-sort-handle")).to be(true)
      expect(card["draggable"]).to be_nil
      expect(cover["aria-controls"]).to eq(dialog["id"])
      expect(dialog.has_attribute?("open")).to be(false)
      expect(dialog.css("a").map { |link| [ link.text, link["href"] ] }).to eq([
        [ I18n.t("bookshelf_entries.actions.details"), book_path(entry.book, return_to: library_path, tab: "reading") ]
      ])
      expect(move_form).to be_nil
    end

    it "renders an empty shelf and its notice when there are no books" do
      sign_in viewer

      get user_library_path(viewer)

      expect(response).to have_http_status(:ok)
      document = Nokogiri::HTML(response.body)
      shelf = document.at_css("#library-bookshelves .bookshelf-shelf")
      expect(shelf).to be_present
      expect(shelf.element_children).to be_empty
      expect(document.text).to include(I18n.t("users.profile.empty_bookshelf"))
    end

    it "keeps the shelf view even when compact view is requested" do
      bookshelf = viewer.bookshelves.create!(name: "LIBRARY_COMPACT_SHELF")
      entry = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "LIBRARY_COMPACT_BOOK")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: bookshelf.id, view: "compact")

      document = Nokogiri::HTML(response.body)

      expect(document.at_css(%(article[data-bookshelf-entry-id="#{entry.id}"] button[data-bookshelf-cover]))).to be_present
    end

    it "does not render a view mode toggle on the library screen" do
      bookshelf = viewer.bookshelves.create!(name: "LIBRARY_VIEW_LINK_SHELF")
      create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "LIBRARY_VIEW_LINK_BOOK")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: bookshelf.id, sort: "title")

      document = Nokogiri::HTML(response.body)

      expect(document.at_css("[data-library-summary] [data-library-view-toggle]")).to be_nil
    end

    it "shows owner management controls on the library screen" do
      bookshelf = viewer.bookshelves.create!(name: "LIBRARY_MANAGED_SHELF", color_key: "yellow")
      second_bookshelf = viewer.bookshelves.create!(name: "LIBRARY_SECOND_MANAGED_SHELF")
      entry = create_bookshelf_entry(user: viewer, bookshelf: bookshelf, book_title: "SELF_LIBRARY_MOVABLE_BOOK")
      sign_in viewer

      get user_library_path(viewer, bookshelf_id: bookshelf.id)

      document = Nokogiri::HTML(response.body)

      expect(response.body).to include(I18n.t("bookshelves.form.title"))
      expect(response.body).to include(second_bookshelf.name)
      expect(response.body).to include('name="return_to"')
      expect(response.body).to include('value="library"')
      edit_buttons = document.css('button[data-action="bookshelf-management-modal#openEdit"]')
      expect(edit_buttons.size).to eq(1)
      expect(document.at_css('[data-library-bookshelf-management] button[data-action="bookshelf-management-modal#openEdit"]')).to be_nil
      expect(document.at_css(%([data-bookshelf-management-modal-target="editPanel"] form[action="#{bookshelf_path(bookshelf)}"]))).to be_present
      expect(document.at_css('#library-bookshelf-management-dialog [data-bookshelf-order-direction]')).to be_nil
      order_dialog = document.at_css("#library-bookshelf-order-dialog")
      expect(order_dialog.at_css('button[data-bookshelf-order-direction="down"]:not([disabled])')).to be_present
      expect(order_dialog.at_css(%(form[action="#{reorder_bookshelves_path}"] button[type="submit"][disabled]))).to be_present
      expect(document.at_css(%(form[action="#{move_bookshelf_entry_path(entry)}"]))).to be_nil
      shelf_panel = document.at_css(".bookshelf-shelf").ancestors("section").first
      expect(shelf_panel["class"].split).to include("border", "border-yellow-600", "shadow-sm")
      expect(document.at_css('a[data-horizontal-scroll-target="selected"]')["class"].split).to include("border-yellow-600")
      shelf_header = shelf_panel.at_css("header")
      expect(shelf_header["class"].split).to include("bg-yellow-50", "px-4", "py-4")
      expect(shelf_header.at_css("h2").text).to eq(bookshelf.name)
      expect(shelf_header.at_css("h2 + [data-bookshelf-book-count]").text).to eq(I18n.t("reading_experience.book_count", count: 1))
      expect(shelf_header.at_css('select[name="sort"]')).to be_present
      settings = shelf_header.at_css('input[type="submit"] + button[data-action="bookshelf-management-modal#openEdit"]')
      expect(settings.text.squish).to eq(I18n.t("bookshelves.form.edit_title"))
      expect(settings["aria-controls"]).to eq("library-bookshelf-management-dialog")
      expect(shelf_header.at_css("h2").parent.next_element["data-bookshelf-visibility"]).to eq(bookshelf.visibility)
      expect(shelf_panel.css("[data-bookshelf-visibility]").size).to eq(1)

      get user_library_path(viewer, bookshelf_id: second_bookshelf.id)

      expect(response.body).to include(I18n.t("bookshelves.actions.destroy"))
      document = Nokogiri::HTML(response.body)
      expect(document.at_css(%([data-bookshelf-management-modal-target="editPanel"] form[action="#{bookshelf_path(second_bookshelf)}"]))).to be_present
    end

    it "does not show management controls to accepted book friends" do
      BookFriendship.create!(requester: viewer, addressee: owner, status: :accepted)
      bookshelf = owner.bookshelves.create!(name: "FRIEND_NO_MANAGE_SHELF", visibility: :public)
      sign_in viewer

      get user_library_path(owner, bookshelf_id: bookshelf.id)

      expect(response.body).to include(I18n.t("users.library.book_friend_read_only_notice"))
      expect(response.body).not_to include(I18n.t("bookshelves.form.title"))
      expect(response.body).not_to include('data-action="bookshelf-management-modal#openEdit"')
      expect(response.body).not_to include(I18n.t("bookshelves.actions.destroy"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_up"))
      expect(response.body).not_to include(I18n.t("bookshelves.actions.move_down"))
      expect(response.body).not_to include(I18n.t("bookshelf_entries.actions.move"))
      expect(response.body).not_to include('name="return_to"')
      document = Nokogiri::HTML(response.body)
      expect(document.at_css("[data-library-bookshelf-management]")).to be_nil
      expect(document.css('button[data-action="bookshelf-management-modal#openCreate"]')).to be_empty
      expect(document.css('[data-bookshelf-management-modal-target="modal"]')).to be_empty
      expect(document.at_css("#library-bookshelf-order-dialog")).to be_nil
    end
  end

  def create_bookshelf_entry(user:, bookshelf:, book_title:)
    book = Book.create!(title: book_title, authors_text: "Library Author")

    user.bookshelf_entries.create!(book: book, bookshelf: bookshelf)
  end
end
