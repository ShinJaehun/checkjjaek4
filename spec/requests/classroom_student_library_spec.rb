require "rails_helper"

RSpec.describe "Classroom student libraries and books", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:other_teacher) { create_user("Other", teacher: true) }
  let(:classroom) { create_classroom(teacher) }
  let(:other_classroom) { create_classroom(other_teacher) }
  let(:student) { create_student(classroom, 1) }
  let(:peer) { create_student(classroom, 2) }
  let(:book) { Book.create!(title: "Reading novel") }
  let(:library_path) { classroom_student_library_path(classroom, student) }
  let(:registration_path) { classroom_student_bookshelf_entries_path(classroom) }
  let(:search_path_in_classroom) { classroom_book_search_path(classroom) }
  let(:detail_path) { classroom_book_path(classroom, book) }
  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }

  def create_user(name, **attributes)
    User.create!(name:, email: "student-library-request-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher)
    Classroom.create!(teacher:, name: "Readers", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def create_student(room, number)
    room.students.create!(name: "Reader #{number}", student_number: number, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
  end

  def login_student(reader = student)
    post public_student_login_path(student_login_token: reader.classroom.student_login_token),
         params: { student_id: reader.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(reader.classroom))
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def search_result(title: "Remote reading novel")
    { title:, isbn: "9780140328721", url: "https://example.com/classroom-novel" }
  end

  it "uses the classroom home, own library, notifications, profile and search modal in the student nav" do
    login_student
    get classroom_path(classroom)
    nav = page.at_css("header[data-controller='mobile-navigation']")
    expect(nav.css("a").map { |link| link["href"] }).to include(
      classroom_path(classroom), library_path, classroom_student_profile_path(classroom, student), notifications_path
    )
    expect(nav.css("a").map { |link| link["href"] }).not_to include(root_path, groups_path, discovery_path, search_path)
    expect(nav.at_css("dialog form[action='#{search_path_in_classroom}']")).to be_present
    expect(nav.at_css("form[action='#{destroy_student_session_path}']")).to be_present
    expect(nav.at_css("button[data-action='mobile-navigation#toggle']")).to be_present

    get classroom_student_profile_path(classroom, student)
    expect(page.at_css("main a[href='#{library_path}']")).to be_present
    get library_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(student.default_bookshelf.name)
  end

  it "opens other students' books at the same classroom detail and bases tabs and registration on the viewer's placement" do
    peer.student_bookshelf_entries.create!(book:)
    login_student
    get classroom_student_library_path(classroom, peer)
    link = page.css("main a").find { |node| node["href"].start_with?("#{detail_path}?") }
    expect(link).to be_present
    get link["href"]
    expect(page.at_css("form[action='#{registration_path}']")).to be_present
    expect(page.at_css("[role='tablist']")).to be_nil

    student.student_bookshelf_entries.create!(book:)
    get detail_path, params: { tab: "jjaeks" }
    expect(page.at_css("#book-reading-tab")["href"]).to start_with("#{detail_path}?")
    expect(page.at_css("#book-jjaeks-tab")["aria-selected"]).to eq("true")
    expect(page.at_css("form[action='#{registration_path}']")).to be_nil
  end

  it "shares search results and external previews inside the classroom without creating books" do
    book
    allow(BookSearches::SearchService).to receive(:call).with(query: "novel", page: 1)
      .and_return(results: [ search_result ], meta: { is_end: false })
    login_student
    origin = library_path
    get search_path_in_classroom, params: { query: "novel", search_origin: origin }
    expect(response).to have_http_status(:ok)
    links = page.css("main a").map { |link| link["href"] }
    lookup = links.find { |href| href.start_with?("#{lookup_classroom_books_path(classroom)}?") }
    expect(links).to include(a_string_starting_with("#{detail_path}?"), a_string_starting_with("#{search_path_in_classroom}?"))
    expect(links).to include(origin)
    next_link = links.find { |href| href.start_with?("#{search_path_in_classroom}?") }
    expect(Rack::Utils.parse_query(URI.parse(next_link).query)).to include("query" => "novel", "page" => "2", "search_origin" => origin)
    expect(page.at_css("main form[action='#{bookshelf_entries_path}']")).to be_nil
    result_token = page.at_css("input[name=search_result_token]")["value"]
    expect(BookSearches::ResultToken.verify(result_token, user: student)).to include(title: "Remote reading novel")
    expect(BookSearches::ResultToken.verify(result_token, user: User.new(id: student.id))).to be_nil

    expect { get lookup }.not_to change(Book, :count)
    expect(response.body).to include("Remote reading novel")
    form = page.at_css("form[action='#{registration_path}']")
    return_path = form.at_css("input[name=return_to]")["value"]
    expect(return_path).to start_with("#{search_path_in_classroom}?")
    expect {
      post registration_path, params: { search_result_token: result_token, bookshelf_entry_source: "book_detail", return_to: return_path },
           headers: stream
    }.to change(Book, :count).by(1).and change(StudentBookActivity, :count).by(1)
    imported = Book.find_by!(title: "Remote reading novel")
    expect(response).to redirect_to(classroom_book_path(classroom, imported, tab: "reading", return_to: return_path))
    expect(student.student_bookshelf_entries.sole.book).to eq(imported)
  end

  it "uses the default for a single shelf and updates the classroom book detail after registration" do
    book
    login_student
    get detail_path
    expect(page.at_css("form[action='#{registration_path}'] input[type=radio]")).to be_nil
    expect {
      post registration_path, params: { book_id: book.id, bookshelf_entry_source: "book_detail", cursor: "invalid" }, headers: stream
    }.to change(StudentBookshelfEntry, :count).by(1).and change(StudentBookActivity, :count).by(1)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("turbo-stream[target='classroom-book-detail'] #book-reading-tab")).to be_present
    expect(response.body).to include(student.default_bookshelf.name)
    expect(student.student_bookshelf_entries.sole.student_bookshelf).to eq(student.default_bookshelf)
  end

  it "updates only the search card with the selected shelf and preserves that placement on resubmission" do
    book
    shelf = student.student_bookshelves.create!(name: "Summer reads")
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    login_student
    get search_path_in_classroom, params: { query: "novel" }
    form = page.at_css("main dialog form[action='#{registration_path}']")
    expect(form.at_css("input[type=radio][checked]")["value"]).to eq(student.default_bookshelf.id.to_s)

    search_return = search_path_in_classroom + "?query=novel&page=1"
    params = { book_id: book.id, bookshelf_entry_source: "book_search", return_to: search_return,
               bookshelf_entry: { bookshelf_id: shelf.id } }
    expect { post registration_path, params:, headers: stream }.to change(StudentBookActivity, :count).by(1)
    expect(response).to have_http_status(:ok)
    expect(page.css("turbo-stream").map { |tag| tag["target"] }).to eq([ "book_search_result_stored_#{book.id}" ])
    expect(response.body).to include(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name))

    params[:bookshelf_entry][:bookshelf_id] = student.default_bookshelf.id
    expect { post registration_path, params:, headers: stream }.not_to change { [ StudentBookshelfEntry.count, StudentBookActivity.count ] }
    expect(student.student_bookshelf_entries.sole.student_bookshelf).to eq(shelf)
    expect(response.body).to include(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: shelf.name))
  end

  it "replaces an external search card in place after importing the book" do
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [ search_result ], meta: { is_end: true })
    login_student
    get search_path_in_classroom, params: { query: "novel" }
    card = page.at_css("main article")
    form = card.at_css("form[action='#{registration_path}']")
    token = form.at_css("input[name=search_result_token]")["value"]
    return_path = form.at_css("input[name=return_to]")["value"]

    expect {
      post registration_path, params: { search_result_token: token, bookshelf_entry_source: "book_search", return_to: return_path },
           headers: stream
    }.to change(Book, :count).by(1).and change(StudentBookActivity, :count).by(1)
    entry = student.student_bookshelf_entries.sole
    result = page.at_css("turbo-stream[target='#{card['id']}']")
    expect(result.at_css("a[href^='#{classroom_book_path(classroom, entry.book)}?']")).to be_present
    expect(result.text).to include(I18n.t("book_search.actions.in_bookshelf", bookshelf_name: student.default_bookshelf.name))
  end

  it "preserves a removed reading record on re-registration and rejects forged shelf ownership" do
    old = student.student_bookshelf_entries.create!(book:)
    record = old.student_book
    record.update!(status: :finished)
    old.destroy!
    foreign_shelf = peer.default_bookshelf
    login_student
    expect {
      post registration_path, params: { book_id: book.id, bookshelf_entry: { bookshelf_id: foreign_shelf.id } }
    }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:not_found)

    expect { post registration_path, params: { book_id: book.id } }.to change(StudentBookActivity, :count).by(1)
    expect(response).to redirect_to(classroom_book_path(classroom, book, tab: "reading"))
    expect(student.student_bookshelf_entries.sole.student_book).to eq(record)
    expect(record.reload).to be_finished
    expect(student.student_books.count).to eq(1)
  end

  it "keeps a shelf ownership error inside the open dialog using the signed error target" do
    book
    student.student_bookshelves.create!(name: "Other shelf")
    login_student
    get detail_path
    dialog = page.at_css("main dialog")
    token = dialog.at_css("input[name=shelf_error_target]")["value"]

    expect {
      post registration_path, params: { book_id: book.id, bookshelf_entry_source: "book_detail", shelf_error_target: token,
                                        bookshelf_entry: { bookshelf_id: peer.default_bookshelf.id } }, headers: stream
    }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:not_found)
    expect(page.css("turbo-stream").map { |tag| tag["target"] }).to eq([ "#{dialog['id']}_error" ])
  end

  it "rejects expired and cross-actor tokens on lookup and registration" do
    expired_token = nil
    travel_to(31.minutes.ago) { expired_token = BookSearches::ResultToken.issue(search_result, user: student) }
    foreign_token = BookSearches::ResultToken.issue(search_result, user: peer)
    login_student
    [ expired_token, foreign_token ].each do |token|
      get lookup_classroom_books_path(classroom), params: { search_result_token: token }
      expect(response).to redirect_to(search_path_in_classroom)
      expect {
        post registration_path, params: { search_result_token: token }
      }.not_to change { [ Book.count, StudentBookshelfEntry.count, StudentBookActivity.count ] }
      expect(response).to redirect_to(search_path_in_classroom)
    end
  end

  it "allows read-only library and book investigation while keeping User reading records out of the classroom" do
    teacher.bookshelf_entries.create!(book:)
    social_post = teacher.jjaeks.create!(content: "General profile post", visibility: :public_jjaek)
    expect(social_post.update_attached_books(books: [ book ])).to be(true)
    public_post = classroom.classroom_jjaeks.create!(student:, content: "Public book post")
    public_post.save_with_books!([ book ])
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private book post")
    private_post.save_with_books!([ book ])
    student.student_bookshelf_entries.create!(book:)

    [ other_teacher, create_user("Reader") ].each do |actor|
      [ detail_path, library_path, search_path_in_classroom ].each do |path|
        sign_in actor
        get path
        expect(response).to have_http_status(:not_found)
      end
    end
    login_student(create_student(other_classroom, 1))
    get detail_path
    expect(response).to have_http_status(:not_found)
    get search_path_in_classroom
    expect(response).to have_http_status(:not_found)
    expect { post registration_path, params: { book_id: book.id } }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:not_found)

    sign_in create_user("Admin", global_admin: true)
    get detail_path
    expect(response).to have_http_status(:ok)
    expect(page.at_css("#classroom_jjaek_#{public_post.id}").text).to include(public_post.content)
    expect(response.body).not_to include(social_post.content, private_post.content)
    expect(page.at_css("#classroom-book-activities")).to be_present
    expect(page.at_css("#book-my-reading, form[action='#{registration_path}']")).to be_nil
    [ search_path_in_classroom, lookup_classroom_books_path(classroom) ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
    expect { post registration_path, params: { book_id: book.id } }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:not_found)

    foreign = create_student(other_classroom, 2)
    get classroom_student_library_path(classroom, foreign)
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    get detail_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("General profile post")
    expect(page.at_css("[role='tablist']")).to be_nil
    expect(page.at_css("form[action='#{registration_path}']")).to be_nil
    expect { post registration_path, params: { book_id: book.id } }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it "rejects inactive and suspended student sessions and leaves ended libraries read-only for current teachers" do
    student.student_bookshelf_entries.create!(book:)
    login_student
    Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!
    post registration_path, params: { book_id: book.id }
    expect(response).to redirect_to(public_student_login_path(student_login_token: classroom.student_login_token))

    Classrooms::UpdateStudent.new(student.reload, actor: teacher).reactivate!
    login_student
    admin = create_user("Admin", global_admin: true)
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get detail_path
    expect(response).to redirect_to(new_student_session_path)

    post user_session_path, params: { user: { email: teacher.email, password: "password123!" } }
    expect(response).to redirect_to(root_path)
    get library_path
    expect(response).to have_http_status(:not_found)
    classroom.close_operation!(actor: teacher, reason: "Term over")
    get library_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(book.title)
    expect(page.at_css("main button[data-action='book-modal#open'][aria-controls='global-book-search-dialog']")).to be_nil
    get detail_path
    expect(response).to have_http_status(:ok)
    expect { post registration_path, params: { book_id: book.id } }.not_to change(StudentBookshelfEntry, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it "preserves regular User search and registration and rejects a Student session at the regular write path" do
    book
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [], meta: { is_end: true })
    login_student
    post bookshelf_entries_path, params: { book_id: book.id }
    expect(response).to redirect_to(new_user_session_path)

    sign_in create_user("General")
    get book_search_path, params: { query: "novel" }
    expect(page.at_css("main form[action='#{bookshelf_entries_path}']")).to be_present
    expect(page.at_css("main form[action='#{registration_path}']")).to be_nil
    expect { post bookshelf_entries_path, params: { book_id: book.id } }
      .to change(BookshelfEntry, :count).by(1).and change(StudentBookshelfEntry, :count).by(0)
  end

  describe "bookshelf management and Transfer Mode" do
    let(:shelves_path) { classroom_student_bookshelves_path(classroom) }
    let(:transfer_path) { classroom_student_library_transfer_path(classroom, student) }
    let(:json) { { "Accept" => "application/json" } }
    let(:default_shelf) { student.default_bookshelf }
    let(:novels) { student.student_bookshelves.create!(name: "Novels", color_key: "blue") }
    let(:comics) { student.student_bookshelves.create!(name: "Comics", color_key: "pink") }

    it "uses the shared shelf UI, selects a shelf, and sorts only that shelf" do
      first = student.student_bookshelf_entries.create!(book:, student_bookshelf: novels)
      second = student.student_bookshelf_entries.create!(book: Book.create!(title: "A Comic"), student_bookshelf: novels)
      student.student_bookshelf_entries.create!(book: Book.create!(title: "Another shelf"))
      login_student

      get library_path, params: { bookshelf_id: novels.id }
      expect(page.css("[data-bookshelf-entry-id]").map { |card| card["data-bookshelf-entry-id"] }).to eq([ first.id.to_s, second.id.to_s ])
      expect(page.at_css("select[name='sort'] option[selected]")["value"]).to eq("manual")
      expect(page.at_css("[data-library-mobile-bookshelf-picker]")).to be_present
      expect(page.at_css("[data-controller='horizontal-scroll']")).to be_present
      expect(page.at_css("main [name='bookshelf[visibility]']")).to be_nil
      expect(page.at_css("[data-library-notes-link]")).to be_nil

      get library_path, params: { bookshelf_id: novels.id, sort: "title" }
      expect(page.css("[data-bookshelf-entry-id]").map { |card| card["data-bookshelf-entry-id"] }).to eq([ second.id.to_s, first.id.to_s ])
    end

    it "shows the shared empty shelf and supports organization with a single bookshelf" do
      login_student
      get library_path
      expect(page.at_css("main .bookshelf-shelf")).to be_present
      expect(page.text).to include(I18n.t("users.profile.empty_bookshelf"))
      expect(page.at_css("main button[aria-controls='global-book-search-dialog']")).to be_present

      get transfer_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("main h1").text).to eq(I18n.t("users.library.transfer.organize"))
      expect(page.at_css("#transfer-target-title").text).to eq(I18n.t("users.library.transfer.organize"))
      expect(page.at_css("main a[data-back-link]")["href"]).to eq(classroom_student_library_path(classroom, student,
        bookshelf_id: default_shelf.id))
      expect(page.at_css("[data-bookshelf-transfer-organize-value='true']")).to be_present
      expect(page.css("[data-bookshelf-transfer-list-role]").map { |list| list["data-bookshelf-transfer-list-role"] }).to eq([ "source" ])
      expect(page.at_css("form[action='#{bulk_destroy_classroom_student_bookshelf_entries_path(classroom)}']")).to be_present
    end

    it "creates and edits a shelf, protects the default and deletes only an empty regular shelf" do
      login_student
      expect {
        post shelves_path, params: { bookshelf: { name: "Poems", color_key: "purple", is_default: true, position: 0, visibility: "private" } }
      }.to change(StudentBookshelf, :count).by(1)
      poems = student.student_bookshelves.find_by!(name: "Poems")
      expect(poems).to have_attributes(is_default: false, position: 1, color_key: "purple")
      expect(response).to redirect_to(classroom_student_library_path(classroom, student, bookshelf_id: poems.id))

      shelf_path = classroom_student_bookshelf_path(classroom, poems)
      patch shelf_path, params: { bookshelf: { name: "Poetry", color_key: "orange" } }
      expect(poems.reload).to have_attributes(name: "Poetry", color_key: "orange")
      patch classroom_student_bookshelf_path(classroom, default_shelf), params: { bookshelf: { name: "Renamed" } }
      expect(response).to have_http_status(:forbidden)
      expect { delete classroom_student_bookshelf_path(classroom, default_shelf) }.not_to change { student.student_bookshelves.count }
      expect(response).to have_http_status(:see_other)
      expect(default_shelf.reload.name).to eq(StudentBookshelf::DEFAULT_NAME)

      entry = student.student_bookshelf_entries.create!(book:, student_bookshelf: poems)
      expect { delete shelf_path }.not_to change { student.student_bookshelves.count }
      expect(response).to have_http_status(:see_other)
      entry.destroy!
      expect { delete shelf_path }.to change { student.student_bookshelves.count }.by(-1)
    end

    it "hides creation at 10 shelves and shows the server error for a direct create request" do
      9.times { |index| student.student_bookshelves.create!(name: "Shelf #{index}") }
      login_student
      get library_path
      expect(page.at_css("button[data-action='bookshelf-management-modal#openCreate']")).to be_nil
      expect(page.at_css("form[action='#{shelves_path}']")).to be_nil
      expect(page.at_css("button[data-action='bookshelf-management-modal#openOrder']")).to be_present

      expect { post shelves_path, params: { bookshelf: { name: "Overflow" } }, headers: stream }.not_to change(StudentBookshelf, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("#library-bookshelf-management-dialog[data-open-on-connect]")).to be_present
      expect(page.text).to include(I18n.t("activerecord.errors.models.student_bookshelf.attributes.base.too_many_bookshelves", count: 10))
    end

    it "reorders only regular shelves and refreshes Turbo with the saved or current order" do
      original = [ novels.id, comics.id ]
      reorder_path = reorder_classroom_student_bookshelves_path(classroom)
      login_student
      patch reorder_path, params: { bookshelf_ids: original.reverse, previous_bookshelf_ids: original, bookshelf_id: novels.id }, headers: stream
      expect(response).to have_http_status(:ok)
      expect(page.css("turbo-stream").map { |tag| tag["target"] }).to contain_exactly("library-bookshelf-order-list", "library-bookshelf-navigation")
      expect(student.student_bookshelves.default_first.pluck(:id)).to eq([ default_shelf.id, *original.reverse ])

      [ original, [ default_shelf.id, novels.id ] ].each do |requested|
        patch reorder_path, params: { bookshelf_ids: requested, previous_bookshelf_ids: original }, headers: stream
        expect(response).to have_http_status(:unprocessable_content)
        expect(page.at_css("turbo-stream[target='library-bookshelf-order-list'] [role='alert']")).to be_present
        expect(student.student_bookshelves.default_first.pluck(:id)).to eq([ default_shelf.id, *original.reverse ])
      end
    end

    it "opens two shelves and moves an existing placement before another book, rejecting stale drags" do
      entry = student.student_bookshelf_entries.create!(book:)
      anchor = student.student_bookshelf_entries.create!(book: Book.create!(title: "Anchor"), student_bookshelf: novels)
      reading_record = entry.student_book
      reading_record.update!(status: :finished)
      login_student

      get library_path
      mode_links = page.css("[data-library-bookshelf-management] a").map { |link| [ link.text.squish, link["href"] ] }
      expect(mode_links).to eq([
        [ I18n.t("users.library.transfer.title"), classroom_student_library_transfer_path(classroom, student, source_bookshelf_id: default_shelf.id) ],
        [ I18n.t("users.library.transfer.organize"), classroom_student_library_transfer_path(classroom, student, mode: "organize", source_bookshelf_id: default_shelf.id) ]
      ])

      get transfer_path, params: { source_bookshelf_id: default_shelf.id, target_bookshelf_id: novels.id }
      expect(response).to have_http_status(:ok)
      back_path = classroom_student_library_path(classroom, student, bookshelf_id: default_shelf.id)
      expect(page.at_css("main h1").text).to eq(I18n.t("users.library.transfer.title"))
      expect(page.at_css("section[data-controller='bookshelf-transfer'] > header a")).to be_nil
      expect(page.at_css("main a[data-back-link]")["href"]).to eq(back_path)
      expect(page.at_css("#mobile-bookshelf-library-link")["href"]).to eq(back_path)
      expect(page.css("main a[href*='mode=organize']")).to be_empty
      panels = page.css("[data-controller='bookshelf-transfer'] .contents [data-bookshelf-transfer-list-role]")
      expect(panels.map { |list| list["data-bookshelf-transfer-bookshelf-id"] }).to eq([ default_shelf.id.to_s, novels.id.to_s ])
      expect(page.at_css("form[action='#{bulk_move_classroom_student_bookshelf_entries_path(classroom)}']")).to be_present

      move_path = move_classroom_student_bookshelf_entry_path(classroom, entry)
      move = { bookshelf_id: novels.id, expected_bookshelf_id: default_shelf.id, before_entry_id: anchor.id,
               source_bookshelf_id: default_shelf.id, target_bookshelf_id: novels.id, return_to: "library_transfer" }
      expect { patch move_path, params: move, headers: json }.not_to change(StudentBookActivity, :count)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["location"]).to eq(classroom_student_library_transfer_path(classroom, student,
        source_bookshelf_id: default_shelf.id, target_bookshelf_id: novels.id))
      expect(novels.student_bookshelf_entries.in_position_order.pluck(:id)).to eq([ entry.id, anchor.id ])
      expect(entry.reload.student_book).to eq(reading_record)
      expect(reading_record.reload).to be_finished

      patch move_path, params: move, headers: json
      expect(response).to have_http_status(:conflict)
      expect(novels.student_bookshelf_entries.in_position_order.pluck(:id)).to eq([ entry.id, anchor.id ])
    end

    it "moves one book from the shared book detail dialog and keeps the link back to Transfer Mode" do
      entry = student.student_bookshelf_entries.create!(book:)
      origin = classroom_student_library_transfer_path(classroom, student, source_bookshelf_id: default_shelf.id,
        target_bookshelf_id: novels.id)
      login_student
      get origin
      link = page.at_css("[data-bookshelf-entry-id='#{entry.id}'] dialog a[href^='#{detail_path}?']")
      get link["href"]
      move_path = move_classroom_student_bookshelf_entry_path(classroom, entry)
      form = page.at_css("#book-move-dialog form[action='#{move_path}']")
      expect(form.at_css("input[name='expected_bookshelf_id']")["value"]).to eq(default_shelf.id.to_s)
      expect(form.at_css("input[name='book_return_to']")["value"]).to eq(origin)

      patch move_path, params: { expected_bookshelf_id: default_shelf.id, bookshelf_id: novels.id,
                                 return_to: "book", book_return_to: origin }
      expect(response).to redirect_to(classroom_book_path(classroom, book, return_to: origin, tab: "reading"))
      expect(entry.reload.student_bookshelf).to eq(novels)
      follow_redirect!
      expect(page.at_css("main a[href='#{origin}']")).to be_present
    end

    it "validates entry order snapshots and rejects foreign ids before changing any positions" do
      first = student.student_bookshelf_entries.create!(book:)
      second = student.student_bookshelf_entries.create!(book: Book.create!(title: "Second"))
      foreign = peer.student_bookshelf_entries.create!(book:)
      original = [ first.id, second.id ]
      path = reorder_classroom_student_bookshelf_entries_path(classroom)
      login_student

      patch path, params: { bookshelf_id: default_shelf.id, bookshelf_entry_ids: original.reverse, previous_bookshelf_entry_ids: original }, headers: json
      expect(response).to have_http_status(:no_content)
      patch path, params: { bookshelf_id: default_shelf.id, bookshelf_entry_ids: original, previous_bookshelf_entry_ids: original }, headers: json
      expect(response).to have_http_status(:conflict)
      patch path, params: { bookshelf_id: default_shelf.id, bookshelf_entry_ids: [ foreign.id, first.id ], previous_bookshelf_entry_ids: original.reverse }, headers: json
      expect(response).to have_http_status(:unprocessable_content)
      expect(default_shelf.student_bookshelf_entries.in_position_order.pluck(:id)).to eq(original.reverse)
    end

    it "moves the entire selection or none and removes placements without deleting reading history" do
      first = student.student_bookshelf_entries.create!(book:)
      second = student.student_bookshelf_entries.create!(book: Book.create!(title: "Second"))
      other = peer.student_bookshelf_entries.create!(book:)
      selected_ids = [ second.id, first.id ]
      activities = student.student_book_activities
      reading_record = first.student_book
      reading_record.update!(status: :finished)
      sticker = StickerDefinition.create!(key: "student-library-transfer", name: "Recommended")
      reading_record.student_book_stickers.create!(sticker_definition: sticker)
      login_student

      move_path = bulk_move_classroom_student_bookshelf_entries_path(classroom)
      move = { source_bookshelf_id: default_shelf.id, target_bookshelf_id: novels.id, bookshelf_entry_ids: selected_ids,
               return_to: "library_organize" }
      expect {
        patch move_path, params: move.merge(bookshelf_entry_ids: [ first.id, other.id ])
      }.not_to change { first.reload.student_bookshelf_id }
      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(I18n.t("bookshelf_entries.alerts.placement_conflict"))

      expect { patch move_path, params: move }.not_to change(StudentBookActivity, :count)
      expect(response).to redirect_to(classroom_student_library_transfer_path(classroom, student,
        mode: "organize", source_bookshelf_id: default_shelf.id))
      expect(novels.student_bookshelf_entries.in_position_order.pluck(:id)).to eq(selected_ids)

      delete bulk_destroy_classroom_student_bookshelf_entries_path(classroom),
        params: { source_bookshelf_id: novels.id, bookshelf_entry_ids: [ first.id, other.id ], return_to: "library_organize" }
      expect(response).to have_http_status(:not_found)
      expect(novels.student_bookshelf_entries.count).to eq(2)

      delete classroom_student_bookshelf_entry_path(classroom, first),
        params: { bookshelf_id: novels.id, return_to: "library" }
      expect(response).to redirect_to(classroom_student_library_path(classroom, student, bookshelf_id: novels.id))
      delete bulk_destroy_classroom_student_bookshelf_entries_path(classroom),
        params: { source_bookshelf_id: novels.id, bookshelf_entry_ids: [ second.id ], return_to: "library_organize" }
      expect(response).to redirect_to(classroom_student_library_transfer_path(classroom, student,
        mode: "organize", source_bookshelf_id: novels.id))
      expect(novels.student_bookshelf_entries).to be_empty
      expect(reading_record.reload).to be_finished
      expect(reading_record.sticker_definitions).to contain_exactly(sticker)
      expect(activities.count).to eq(2)
      expect(activities.pluck(:student_bookshelf_entry_id)).to eq([ nil, nil ])
    end

    it "keeps a peer's library read-only in recent registration order and scopes all mutation targets to the owner" do
      older = student.student_bookshelf_entries.create!(book:)
      recent = student.student_bookshelf_entries.create!(book: Book.create!(title: "Recent"))
      older.touch(time: 1.minute.from_now)
      login_student(peer)
      get library_path
      expect(response).to have_http_status(:ok)
      expect(page.css("[data-bookshelf-entry-id]").map { |card| card["data-bookshelf-entry-id"] }).to eq([ recent.id.to_s, older.id.to_s ])
      expect(page.at_css("select[name='sort'] option[selected]")["value"]).to eq("recent")
      expect(page.at_css("[data-library-bookshelf-management], [data-controller='bookshelf-entries-sort']")).to be_nil
      get transfer_path
      expect(response).to have_http_status(:forbidden)

      patch classroom_student_bookshelf_path(classroom, novels), params: { bookshelf: { name: "Tampered" } }
      expect(response).to have_http_status(:not_found)
      entry = peer.student_bookshelf_entries.create!(book:)
      patch move_classroom_student_bookshelf_entry_path(classroom, entry),
        params: { bookshelf_id: novels.id, expected_bookshelf_id: peer.default_bookshelf.id }, headers: json
      expect(response).to have_http_status(:not_found)
      expect(entry.reload.student_bookshelf).to eq(peer.default_bookshelf)
      delete classroom_student_bookshelf_entry_path(classroom, older)
      expect(response).to have_http_status(:not_found)
      expect(older.reload.student_bookshelf).to eq(default_shelf)
    end

    it "denies transfer and mutations for teachers and outsiders, including after the classroom ends" do
      sign_in teacher
      get transfer_path
      expect(response).to have_http_status(:forbidden)
      post shelves_path, params: { bookshelf: { name: "Teacher shelf" } }
      expect(response).to have_http_status(:forbidden)

      classroom.close_operation!(actor: teacher, reason: "Term over")
      get library_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("[data-library-bookshelf-management]")).to be_nil
      patch reorder_classroom_student_bookshelf_entries_path(classroom), params: { bookshelf_id: default_shelf.id }, headers: json
      expect(response).to have_http_status(:forbidden)

      shelves = [ default_shelf, novels ]
      [ other_teacher, create_user("LibraryAdmin", global_admin: true) ].each do |actor|
        sign_in actor
        get transfer_path
        expect(response).to have_http_status(:not_found)

        shelves.each do |shelf|
          sign_in actor
          expect { delete classroom_student_bookshelf_path(classroom, shelf) }.not_to change(StudentBookshelf, :count)
          expect(response).to have_http_status(:not_found)
        end
      end
    end

    it "denies administrator registration, shelf changes and placement changes in every readable classroom state" do
      admin = create_user("LibraryAdmin", global_admin: true)
      entry = student.student_bookshelf_entries.create!(book:)
      unregistered_book = Book.create!(title: "Unregistered book")
      target_shelf = novels

      %i[active suspended inactive].each do |status|
        classroom.suspend_operation!(actor: admin, reason: "Review") if status == :suspended
        classroom.close_operation!(actor: teacher, reason: "Term over") if status == :inactive

        sign_in admin
        get transfer_path
        expect(response).to have_http_status(:not_found)
        expect {
          sign_in admin
          post registration_path, params: { book_id: unregistered_book.id }, headers: stream
          expect(response).to have_http_status(:not_found)
          sign_in admin
          post shelves_path, params: { bookshelf: { name: "New shelf", color_key: "blue" } }
          expect(response).to have_http_status(:not_found)
          sign_in admin
          patch classroom_student_bookshelf_path(classroom, target_shelf), params: { bookshelf: { name: "Renamed shelf" } }
          expect(response).to have_http_status(:not_found)
          sign_in admin
          patch move_classroom_student_bookshelf_entry_path(classroom, entry),
            params: { bookshelf_id: target_shelf.id, expected_bookshelf_id: default_shelf.id }, headers: json
          expect(response).to have_http_status(:not_found)
          sign_in admin
          delete classroom_student_bookshelf_entry_path(classroom, entry)
          expect(response).to have_http_status(:not_found)
          sign_in admin
          delete classroom_student_bookshelf_path(classroom, target_shelf)
          expect(response).to have_http_status(:not_found)
        }.not_to change { [ StudentBookshelf.count, StudentBookshelfEntry.count, StudentBook.count, StudentBookActivity.count ] }
        expect(target_shelf.reload.name).to eq("Novels")
        expect(entry.reload.student_bookshelf).to eq(default_shelf)
      end
    end

    it "blocks shelf changes when an existing student session loses access" do
      entry = student.student_bookshelf_entries.create!(book:)
      login_student
      Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!

      expect { delete classroom_student_bookshelf_entry_path(classroom, entry) }.not_to change(StudentBookshelfEntry, :count)
      expect(response).to redirect_to(public_student_login_path(student_login_token: classroom.student_login_token))

      Classrooms::UpdateStudent.new(student.reload, actor: teacher).reactivate!
      login_student
      classroom.suspend_operation!(actor: create_user("SuspensionAdmin", global_admin: true), reason: "Review")

      expect { post shelves_path, params: { bookshelf: { name: "Suspended" } } }.not_to change(StudentBookshelf, :count)
      expect(response).to redirect_to(new_student_session_path)
    end
  end
end
