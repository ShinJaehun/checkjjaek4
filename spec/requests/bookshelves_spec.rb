require "rails_helper"

RSpec.describe "Bookshelves", type: :request do
  let!(:user) { User.create!(name: "Shelf Owner", email: "bookshelves-owner@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:other_user) { User.create!(name: "Other Owner", email: "bookshelves-other@example.com", password: "password123!", password_confirmation: "password123!") }

  it "creates a non-default bookshelf for the current user" do
    sign_in user

    expect {
      post bookshelves_path, params: {
        bookshelf: {
          name: "수업 추천",
          visibility: "book_friends",
          color_key: "purple",
          is_default: true,
          user_id: other_user.id
        }
      }
    }.to change(user.bookshelves, :count).by(1)

    bookshelf = user.bookshelves.order(:created_at).last
    expect(other_user.bookshelves.count).to eq(1)
    expect(bookshelf.name).to eq("수업 추천")
    expect(bookshelf.visibility).to eq("book_friends")
    expect(bookshelf.color_key).to eq("purple")
    expect(bookshelf.is_default).to be(false)
    expect(bookshelf.position).to eq(1)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(flash[:notice]).to include("수업 추천")
  end

  it "defaults color_key to stone when creating a bookshelf without color_key" do
    sign_in user

    post bookshelves_path, params: { bookshelf: { name: "기본색 책장", visibility: "public" } }

    expect(user.bookshelves.order(:created_at).last.color_key).to eq("stone")
  end

  it "does not create a duplicate bookshelf name for the same user" do
    user.bookshelves.create!(name: "중복 책장")
    sign_in user

    expect {
      post bookshelves_path, params: { bookshelf: { name: "중복 책장", visibility: "public" } }
    }.not_to change(Bookshelf, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
    expect(response.body).to include("중복 책장")
  end

  it "does not create more than twenty bookshelves for one user" do
    19.times { |index| user.bookshelves.create!(name: "Limit Shelf #{index}") }
    sign_in user

    expect {
      post bookshelves_path, params: { bookshelf: { name: "초과 책장", visibility: "private" } }
    }.not_to change(Bookshelf, :count)

    expect(response).to have_http_status(:unprocessable_content)
    message = I18n.t("activerecord.errors.models.bookshelf.attributes.base.too_many_bookshelves", count: Bookshelf::MAX_PER_USER)
    expect(response.body).to include(message)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{bookshelves_path}']")
    expect(form.at_css(".border-red-200 p").text).to eq(message)
    expect(form.css(".border-red-200 li")).to be_empty
  end

  it "lists multiple bookshelf errors in validation order and keeps the submitted name" do
    sign_in user
    attributes = { name: "보존할 이름", visibility: "everyone", color_key: "black" }
    invalid_bookshelf = user.bookshelves.build(attributes)
    invalid_bookshelf.valid?

    post bookshelves_path, params: { bookshelf: attributes }

    expect(response).to have_http_status(:unprocessable_content)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{bookshelves_path}']")
    messages = form.css(".border-red-200 ul.list-disc li").map(&:text)
    expect(messages.size).to be >= 2
    expect(messages).to eq(invalid_bookshelf.errors.full_messages)
    expect(form.at_css('input[name="bookshelf[name]"]')["value"]).to eq(attributes[:name])
  end

  it "does not create a bookshelf with an unsupported visibility" do
    sign_in user

    expect {
      post bookshelves_path, params: { bookshelf: { name: "이상한 공개범위", visibility: "everyone" } }
    }.not_to change(Bookshelf, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
  end

  it "does not create a bookshelf with an unsupported color_key" do
    sign_in user

    expect {
      post bookshelves_path, params: { bookshelf: { name: "이상한 색상", visibility: "public", color_key: "black" } }
    }.not_to change(Bookshelf, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
  end

  it "requires a signed-in user" do
    post bookshelves_path, params: { bookshelf: { name: "비로그인 책장", visibility: "public" } }

    expect(response).to redirect_to(new_user_session_path)
  end

  it "updates an owned non-default bookshelf name, visibility, and color_key" do
    bookshelf = user.bookshelves.create!(name: "수정 전", visibility: :public)
    sign_in user

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "수정 후", visibility: "private", color_key: "blue", is_default: true } }

    expect(response).to redirect_to(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(bookshelf.reload.name).to eq("수정 후")
    expect(bookshelf.visibility).to eq("private")
    expect(bookshelf.color_key).to eq("blue")
    expect(bookshelf.is_default).to be(false)
    expect(flash[:notice]).to include("수정 후")
  end

  it "does not update the default bookshelf" do
    bookshelf = user.default_bookshelf
    sign_in user

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "기본 수정", visibility: "private", color_key: "pink", is_default: false } }

    expect(response).to redirect_to(root_path)
    expect(bookshelf.reload.name).to eq(Bookshelf::DEFAULT_NAME)
    expect(bookshelf.visibility).to eq("public")
    expect(bookshelf.color_key).to eq("stone")
    expect(bookshelf.is_default).to be(true)
  end

  it "does not update another user's bookshelf" do
    bookshelf = other_user.bookshelves.create!(name: "남의 책장", visibility: :public)
    sign_in user

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "가로챈 이름", visibility: "private" } }

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).not_to eq(I18n.t("bookshelves.alerts.stale_action"))
    expect(bookshelf.reload.name).to eq("남의 책장")
    expect(bookshelf.visibility).to eq("public")
  end

  it "redirects a stale update without changing remaining bookshelves" do
    remaining = user.bookshelves.create!(name: "남은 책장", visibility: :public)
    deleted = user.bookshelves.create!(name: "삭제된 수정 대상", visibility: :private)
    deleted_id = deleted.id
    deleted.destroy!
    bookshelves_before = user.bookshelves.order(:id).pluck(:id, :name, :visibility, :color_key, :position)
    sign_in user

    expect {
      patch bookshelf_path(deleted_id), params: { bookshelf: { name: "늦은 수정", visibility: "book_friends" } }
    }.not_to change { [ Bookshelf.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user))
    expect(flash[:alert]).to eq(I18n.t("bookshelves.alerts.stale_action"))
    expect(user.bookshelves.order(:id).pluck(:id, :name, :visibility, :color_key, :position)).to eq(bookshelves_before)
    expect(remaining.reload.name).to eq("남은 책장")
  end

  it "rerenders the library bookshelf section when update validation fails" do
    user.bookshelves.create!(name: "중복 이름", visibility: :public)
    bookshelf = user.bookshelves.create!(name: "수정 대상", visibility: :book_friends, color_key: "blue")
    book = Book.create!(title: "수정 실패에도 보이는 책", authors_text: "저자")
    first = user.bookshelf_entries.create!(book:, bookshelf:, updated_at: 2.days.ago)
    second = user.bookshelf_entries.create!(book: Book.create!(title: "더 최근에 담은 책"), bookshelf:)
    sign_in user

    get user_library_path(user, bookshelf_id: bookshelf.id)
    normal_selection = Nokogiri::HTML(response.body).at_css("[data-library-mobile-bookshelf-picker] summary").text.squish
    expect(normal_selection).to eq("#{bookshelf.name} (2)")

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "중복 이름", visibility: "private", color_key: "red" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
    expect(response.body).to include("수정 실패에도 보이는 책")
    expect(response.body).to include("중복 이름")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-library-mobile-bookshelf-picker] summary").text.squish).to eq(normal_selection)
    expect(page.at_css('select[name="sort"] option[selected]')["value"]).to eq("manual")
    expect(page.css("[data-bookshelf-entry-id]").map { |node| node["data-bookshelf-entry-id"].to_i }).to eq([ first.id, second.id ])
    modal = page.at_css("#library-bookshelf-management-dialog[data-open-on-connect]")
    expect(modal.at_css("h2[id='#{modal['aria-labelledby']}']").text.squish).to eq(I18n.t("bookshelves.form.edit_dialog_title"))
    edit_form = page.at_css("form[action='#{bookshelf_path(bookshelf)}']")
    expect(edit_form.at_css('input[name="bookshelf[name]"]')["value"]).to eq("중복 이름")
    expect(edit_form.at_css('input[type="radio"][name="bookshelf[visibility]"][checked]')["value"]).to eq("private")
    expect(edit_form.at_css('input[type="radio"][name="bookshelf[color_key]"][checked]')["value"]).to eq("red")
    expect(JSON.parse(edit_form["data-saved-settings"])).to eq("name" => "수정 대상", "visibility" => "book_friends", "color_key" => "blue")
    expect(bookshelf.reload.name).to eq("수정 대상")
    expect(bookshelf.visibility).to eq("book_friends")
  end

  it "keeps the selected bookshelf and explicit sort when creation fails" do
    shelf = user.bookshelves.create!(name: "선택한 책장", visibility: :private)
    user.bookshelf_entries.create!(book: Book.create!(title: "선택한 책장의 책"), bookshelf: shelf)
    sign_in user

    get user_library_path(user, bookshelf_id: shelf.id, sort: "title")
    form = Nokogiri::HTML(response.body).at_css("form[action='#{bookshelves_path}']")
    selection = form.css('input[name="bookshelf_id"], input[name="sort"]').to_h { |input| [ input["name"], input["value"] ] }
    expect(selection).to eq("bookshelf_id" => shelf.id.to_s, "sort" => "title")

    post bookshelves_path, params: selection.merge(bookshelf: { name: shelf.name, visibility: "private" })

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-library-mobile-bookshelf-picker] summary").text.squish).to eq("#{shelf.name} (1)")
    modal = page.at_css("#library-bookshelf-management-dialog[data-open-on-connect]")
    expect(modal.at_css("h2[id='#{modal['aria-labelledby']}']").text.squish).to eq(I18n.t("bookshelves.form.title"))
    create_form = page.at_css("form[action='#{bookshelves_path}']")
    expect(create_form.at_css('input[type="radio"][name="bookshelf[visibility]"][checked]')["value"]).to eq("private")
    expect(page.at_css('select[name="sort"] option[selected]')["value"]).to eq("title")
    expect(page.text).to include("선택한 책장의 책")
  end

  it "rerenders the library bookshelf section when update visibility is unsupported" do
    bookshelf = user.bookshelves.create!(name: "공개범위 수정 대상", visibility: :public)
    sign_in user

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "공개범위 수정 대상", visibility: "everyone" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
    expect(bookshelf.reload.visibility).to eq("public")
  end

  it "rerenders the library bookshelf section when update color_key is unsupported" do
    bookshelf = user.bookshelves.create!(name: "색상 수정 대상", visibility: :public, color_key: "green")
    sign_in user

    patch bookshelf_path(bookshelf), params: { bookshelf: { name: "색상 수정 대상", visibility: "public", color_key: "black" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("users.profile.bookshelf_tabs"))
    expect(bookshelf.reload.color_key).to eq("green")
  end

  it "deletes an empty owned non-default bookshelf" do
    bookshelf = user.bookshelves.create!(name: "빈 책장", visibility: :private)
    default_bookshelf = user.default_bookshelf
    sign_in user

    expect {
      delete bookshelf_path(bookshelf)
    }.to change(user.bookshelves, :count).by(-1)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: default_bookshelf.id))
    expect(flash[:notice]).to include("빈 책장")
  end

  it "redirects a duplicate destroy without another deletion" do
    deleted = user.bookshelves.create!(name: "이미 삭제된 빈 책장")
    deleted_id = deleted.id
    sign_in user

    delete bookshelf_path(deleted_id)
    expect(response).to have_http_status(:see_other)
    expect(Bookshelf.exists?(deleted_id)).to be(false)

    expect {
      delete bookshelf_path(deleted_id)
    }.not_to change { [ Bookshelf.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user))
    expect(flash[:alert]).to eq(I18n.t("bookshelves.alerts.stale_action"))
  end

  it "renders a destroy confirmation for an empty regular bookshelf" do
    bookshelf = user.bookshelves.create!(name: "삭제 확인 책장", visibility: :private)
    sign_in user

    get user_library_path(user, bookshelf_id: bookshelf.id)

    destroy_form = bookshelf_destroy_form(response.body, bookshelf)

    expect(destroy_form).to be_present
    expect(destroy_form["data-turbo-confirm"]).to eq(I18n.t("bookshelves.confirm_destroy"))
  end

  it "does not delete the default bookshelf" do
    bookshelf = user.default_bookshelf
    sign_in user

    expect {
      delete bookshelf_path(bookshelf)
    }.not_to change(Bookshelf, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(flash[:alert]).to eq(I18n.t("bookshelves.alerts.default_destroy_denied"))
    expect(Bookshelf.exists?(bookshelf.id)).to be(true)
  end

  it "does not delete another user's bookshelf" do
    bookshelf = other_user.bookshelves.create!(name: "남의 빈 책장", visibility: :public)
    sign_in user

    expect {
      delete bookshelf_path(bookshelf)
    }.not_to change(Bookshelf, :count)

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(Bookshelf.exists?(bookshelf.id)).to be(true)
  end

  it "does not delete a non-empty bookshelf" do
    bookshelf = user.bookshelves.create!(name: "책 있는 책장", visibility: :public)
    book = Book.create!(title: "삭제 막는 책", authors_text: "저자")
    entry = user.bookshelf_entries.create!(book:, bookshelf:)
    sign_in user

    expect {
      delete bookshelf_path(bookshelf)
    }.to change(Bookshelf, :count).by(0)
      .and change(BookshelfEntry, :count).by(0)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(flash[:alert]).to eq(I18n.t("bookshelves.alerts.not_empty"))
    expect(Bookshelf.exists?(bookshelf.id)).to be(true)
    expect(BookshelfEntry.exists?(entry.id)).to be(true)
  end

  it "rejects deletion from a page that showed the bookshelf before a book was added" do
    bookshelf = user.bookshelves.create!(name: "삭제 화면을 연 책장")
    book = Book.create!(title: "그사이 담은 책")
    sign_in user

    get user_library_path(user, bookshelf_id: bookshelf.id)
    expect(bookshelf_destroy_form(response.body, bookshelf)).to be_present

    post bookshelf_entries_path, params: { book_id: book.id, bookshelf_entry: { bookshelf_id: bookshelf.id } }
    expect(response).to redirect_to(book_path(book))
    entry = user.bookshelf_entries.find_by!(book:)

    expect do
      delete bookshelf_path(bookshelf)
    end.not_to change { [ Bookshelf.count, entry.reload.attributes ] }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(flash[:alert]).to eq(I18n.t("bookshelves.alerts.not_empty"))
  end

  it "renders a not-empty notice instead of destroy controls for a non-empty bookshelf" do
    bookshelf = user.bookshelves.create!(name: "삭제 불가 책장", visibility: :public)
    book = Book.create!(title: "삭제 불가 책", authors_text: "저자")
    user.bookshelf_entries.create!(book:, bookshelf:)
    sign_in user

    get user_library_path(user, bookshelf_id: bookshelf.id)

    destroy_form = bookshelf_destroy_form(response.body, bookshelf)

    expect(response.body).to include(I18n.t("bookshelves.alerts.not_empty"))
    expect(destroy_form).to be_nil
  end


  it "returns the batch-save result and updated navigation without changing the selected bookshelf" do
    first = user.bookshelves.create!(name: "첫 일반", visibility: :private, color_key: "red")
    second = user.bookshelves.create!(name: "둘째 일반", visibility: :book_friends, color_key: "purple")
    sign_in user

    patch reorder_bookshelves_path,
          params: { bookshelf_ids: [ second.id, first.id ], previous_bookshelf_ids: [ first.id, second.id ],
                    bookshelf_id: first.id, sort: "title" },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(ordered_regular_bookshelves(user)).to eq([ second, first ])
    document = Nokogiri::HTML(response.body)
    list = document.at_css('turbo-stream[target="library-bookshelf-order-list"]')
    expect(list.at_css("[data-bookshelf-order-saved]")).to be_present
    expect(list.css("li").map { |row| row["data-bookshelf-order-row"].to_i }).to eq([ user.default_bookshelf.id, second.id, first.id ])
    first_row = list.at_css(%(li[data-bookshelf-order-row="#{first.id}"]))
    second_row = list.at_css(%(li[data-bookshelf-order-row="#{second.id}"]))
    expect(first_row.at_css('span.rounded-full.bg-red-600[aria-hidden="true"]')).to be_present
    expect(second_row.at_css('span.rounded-full.bg-purple-600[aria-hidden="true"]')).to be_present
    expect(first_row.at_css('[data-bookshelf-visibility="private"]').text).to eq(I18n.t("bookshelves.visibility.private"))
    expect(second_row.at_css('[data-bookshelf-visibility="book_friends"]').text).to eq(I18n.t("bookshelves.visibility.book_friends"))
    expect(second_row.at_css('button[data-bookshelf-order-direction="up"][disabled]')).to be_present
    expect(first_row.at_css('button[data-bookshelf-order-direction="down"][disabled]')).to be_present
    navigation = document.at_css('turbo-stream[target="library-bookshelf-navigation"]')
    expect(navigation.at_css('a[aria-current="page"]')["href"]).to eq(user_library_path(user, bookshelf_id: first.id, sort: "title"))
    expect(navigation.css('[data-horizontal-scroll-target="scroller"] a').map(&:text).map(&:squish)).to eq(
      [ "#{user.default_bookshelf.name} (0)", "#{second.name} (0)", "#{first.name} (0)" ]
    )
  end

  it "streams the remaining saved order when the submitted bookshelf has been deleted" do
    first = user.bookshelves.create!(name: "첫 일반")
    deleted = user.bookshelves.create!(name: "삭제된 일반")
    last = user.bookshelves.create!(name: "마지막 일반")
    deleted.destroy!
    sign_in user

    expect {
      patch reorder_bookshelves_path,
            params: { bookshelf_ids: [ deleted.id, first.id, last.id ], previous_bookshelf_ids: [ first.id, deleted.id, last.id ],
                      bookshelf_id: first.id },
            headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change { [ ordered_regular_bookshelves(user).map(&:position), Bookshelf.count, BookshelfEntry.count, BookActivity.count ] }

    expect(response).to have_http_status(:unprocessable_content)
    list = Nokogiri::HTML(response.body).at_css('turbo-stream[target="library-bookshelf-order-list"]')
    expect(list.at_css('[role="alert"]').text.squish).to eq(I18n.t("bookshelves.alerts.order_failed"))
    expect(list.at_css("[data-bookshelf-order-saved]")).to be_nil
    expect(list.css("li").map { |row| row["data-bookshelf-order-row"].to_i }).to eq([ user.default_bookshelf.id, first.id, last.id ])
  end

  it "saves a batch order once, rejects stale changes and streams the saved order" do
    fixed = user.default_bookshelf
    first = user.bookshelves.create!(name: "첫 일반")
    second = user.bookshelves.create!(name: "둘째 일반")
    last = user.bookshelves.create!(name: "마지막 일반")
    sign_in user
    headers = { "Accept" => "text/vnd.turbo-stream.html" }
    previous = [ first.id, second.id, last.id ]
    ordered = [ last.id, first.id, second.id ]
    context = { previous_bookshelf_ids: previous, bookshelf_id: first.id, sort: "title" }

    patch reorder_bookshelves_path, params: context.merge(bookshelf_ids: ordered), headers: headers

    expect(response).to have_http_status(:ok)
    expect(ordered_regular_bookshelves(user).map(&:id)).to eq(ordered)
    document = Nokogiri::HTML(response.body)
    list = document.at_css('turbo-stream[target="library-bookshelf-order-list"]')
    expect(list.css("li").map { |row| row["data-bookshelf-order-row"].to_i }).to eq([ fixed.id, *ordered ])
    navigation = document.at_css('turbo-stream[target="library-bookshelf-navigation"]')
    expect(navigation.at_css('a[aria-current="page"]')["href"]).to eq(user_library_path(user, bookshelf_id: first.id, sort: "title"))

    expect {
      patch reorder_bookshelves_path, params: context.merge(bookshelf_ids: ordered), headers: headers
    }.not_to change { user.bookshelves.default_first.pluck(:id, :position, :updated_at) }
    expect(response).to have_http_status(:ok)

    patch reorder_bookshelves_path, params: context.merge(bookshelf_ids: [ second.id, last.id, first.id ]), headers: headers

    expect(response).to have_http_status(:unprocessable_content)
    list = Nokogiri::HTML(response.body).at_css('turbo-stream[target="library-bookshelf-order-list"]')
    expect(list.at_css('[role="alert"]').text.squish).to eq(I18n.t("bookshelves.alerts.order_failed"))
    expect(list.css("li").map { |row| row["data-bookshelf-order-row"].to_i }).to eq([ fixed.id, *ordered ])
    expect(user.bookshelves.default_first.pluck(:id)).to eq([ fixed.id, *ordered ])
    expect(fixed.reload.position).to eq(0)
  end

  it "rejects default, foreign and duplicate IDs in a batch order" do
    fixed = user.default_bookshelf
    first = user.bookshelves.create!(name: "첫 일반")
    second = user.bookshelves.create!(name: "둘째 일반")
    foreign = other_user.bookshelves.create!(name: "다른 사용자의 책장")
    sign_in user

    [ [ fixed.id, first.id ], [ foreign.id, first.id ], [ first.id, first.id ] ].each do |ids|
      expect {
        patch reorder_bookshelves_path,
              params: { bookshelf_ids: ids, previous_bookshelf_ids: [ first.id, second.id ] },
              headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.not_to change { Bookshelf.order(:id).pluck(:id, :position) }
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "requires an authenticated user to save a bookshelf order" do
    first = user.bookshelves.create!(name: "첫 일반")
    second = user.bookshelves.create!(name: "둘째 일반")

    expect {
      patch reorder_bookshelves_path, params: { bookshelf_ids: [ second.id, first.id ], previous_bookshelf_ids: [ first.id, second.id ] }
    }.not_to change { user.bookshelves.default_first.pluck(:id, :position) }
    expect(response).to redirect_to(new_user_session_path)
  end

  def ordered_regular_bookshelves(owner)
    owner.bookshelves.where(is_default: false).default_first.to_a
  end

  def bookshelf_destroy_form(response_body, bookshelf)
    doc = Nokogiri::HTML(response_body)

    doc.css(%(form[action="#{bookshelf_path(bookshelf)}"])).find do |form|
      form.at_css(%(input[name="_method"][value="delete"]))
    end
  end
end
