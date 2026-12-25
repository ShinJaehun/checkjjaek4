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
    Classroom.create!(teacher:, name: "Readers", application_purpose: "Read together", lifecycle_status: :active, approved_at: Time.current)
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
      post registration_path, params: { book_id: book.id, bookshelf_entry_source: "book_detail" }, headers: stream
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

  it "limits classroom access to its members and keeps teacher and general User reading records out of the classroom detail" do
    teacher.bookshelf_entries.create!(book:)
    social_post = teacher.jjaeks.create!(content: "General profile post", visibility: :public_jjaek)
    expect(social_post.update_attached_books(books: [ book ])).to be(true)
    [ other_teacher, create_user("Reader"), create_user("Admin", global_admin: true) ].each do |actor|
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
end
