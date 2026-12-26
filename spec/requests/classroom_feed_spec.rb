require "rails_helper"

RSpec.describe "Classroom feed", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:teacher) { create_user("teacher", teacher: true) }
  let(:other_teacher) { create_user("other", teacher: true) }
  let(:member) { create_user("member") }
  let(:admin) { create_user("admin", global_admin: true) }
  let(:classroom) { create_classroom(teacher, "Readers") }
  let(:other_classroom) { create_classroom(other_teacher, "Other readers") }
  let(:student) { create_student(classroom, 1) }
  let(:classroom_post) { classroom.classroom_jjaeks.create!(user: teacher, content: "A classroom post #red") }
  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }

  def create_user(name, **attributes)
    User.create!(name:, email: "classroom-feed-#{name}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher, name)
    Classroom.create!(teacher:, name:, description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def create_student(room, number)
    room.students.create!(name: "Student #{number}", student_number: number, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
  end

  def login_student(reader = student)
    post public_student_login_path(student_login_token: reader.classroom.student_login_token),
         params: { student_id: reader.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(reader.classroom))
  end

  def publish(content, selected_books: [ "" ], headers: {})
    post classroom_jjaeks_path(classroom), params: { classroom_jjaek: { content: }, selected_books: }, headers:
  end

  def edit_post(record, content, version:, **attributes)
    patch classroom_jjaek_path(classroom, record),
          params: { classroom_jjaek: { content:, edit_version: version }, **attributes }
  end

  def selection_for(actor, title: "External book", isbn: "9780140328721", url: "https://example.com/novel")
    token = BookSearches::ResultToken.issue({ title:, isbn:, url: }, user: actor)
    "result:#{token}"
  end

  def feed_ids
    Nokogiri::HTML(response.body).css("#feed-items > article, turbo-stream[target='feed-items'] template > article").map { |card| card["id"] }
  end

  it "lets teachers and students post, edit and delete their own posts without changing general content" do
    sign_in teacher
    expect { publish("Teacher #entry") }.to change(ClassroomJjaek, :count).by(1).and change(Jjaek, :count).by(0)
    teacher_post = classroom.classroom_jjaeks.sole
    expect(teacher_post.user_id).to eq(teacher.id)
    edit_post(teacher_post, "Teacher revised", version: 0)
    expect(response).to redirect_to(classroom_jjaek_path(classroom, teacher_post))
    expect(teacher_post.reload.content).to eq("Teacher revised")
    delete classroom_jjaek_path(classroom, teacher_post)
    expect(ClassroomJjaek.exists?(teacher_post.id)).to be(false)

    login_student
    publish("Student #entry", headers: stream)
    expect(response).to redirect_to(classroom_path(classroom))
    student_post = classroom.classroom_jjaeks.sole
    expect(student_post).to have_attributes(student_id: student.id, user_id: nil)
    edit_post(student_post, "Student revised", version: 0)
    expect(student_post.reload.content).to eq("Student revised")

    sign_in teacher
    edit_post(student_post, "Overwrite", version: 1)
    expect(response).to have_http_status(:forbidden)
    delete classroom_jjaek_path(classroom, student_post), headers: stream
    expect(response).to have_http_status(:forbidden)
    expect(student_post.reload.content).to eq("Student revised")

    login_student
    delete classroom_jjaek_path(classroom, student_post)
    expect(ClassroomJjaek.exists?(student_post.id)).to be(false)
  end

  it "preserves comments and likes after deleting a post with comments" do
    login_student
    parent = classroom_post
    comments_path = classroom_jjaek_comments_path(classroom, parent)
    like_path = classroom_jjaek_like_path(classroom, parent)

    post comments_path, params: { classroom_comment: { content: "Keep #CommentTag" } }, headers: stream
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Keep #CommentTag")
    comment = parent.comments.sole
    comment_card = Nokogiri::HTML(response.body).at_css("#classroom_comment_#{comment.id}")
    expect(comment_card.at_css("a[href='#{classroom_student_profile_path(classroom, student)}'] img")).to be_present
    expect(comment_card.at_css("time")["datetime"]).to eq(comment.created_at.iso8601)
    panel = Nokogiri::HTML(response.body).at_css("turbo-frame#comments_classroom_jjaek_#{parent.id}")
    expect(panel.at_css("h2 + button").text.strip).to eq(I18n.t("comments.actions.close_inline"))
    comment_path = classroom_jjaek_comment_path(classroom, parent, comment)
    expect(ClassroomJjaekTag.where(name: "commenttag")).to be_empty
    expect { 2.times { post like_path, headers: stream } }.to change(parent.likes, :count).by(1)

    sign_in teacher
    patch comment_path, params: { classroom_comment: { content: "Overwrite", edit_version: 0 } }
    expect(response).to have_http_status(:forbidden)
    delete classroom_jjaek_path(classroom, parent)
    expect(parent.reload).to be_deleted

    login_student
    get classroom_jjaek_path(classroom, parent, comments: "1")
    expect(response.body).to include("Keep #CommentTag", I18n.t("jjaeks.labels.deleted"))
    expect(response.body).not_to include("A classroom post")
    post comments_path, params: { classroom_comment: { content: "Too late" } }, headers: stream
    expect(response).to have_http_status(:forbidden)
    post like_path
    expect(response).to have_http_status(:forbidden)
    patch comment_path, params: { classroom_comment: { content: "Still editable", edit_version: 0 } }, headers: stream
    expect(response.body).to include("Still editable")
    expect(comment.reload.content).to eq("Still editable")

    delete like_path, headers: stream
    expect(parent.likes).to be_empty
    delete comment_path, headers: stream
    expect(parent.comments).to be_empty
    expect(parent.reload).to be_deleted
  end

  it "rejects stale post, attachment-only and comment edits without applying side effects" do
    sign_in teacher
    first = Book.create!(title: "First book")
    second = Book.create!(title: "Second book")
    parent = classroom_post
    version = parent.edit_version
    edit_post(parent, parent.content, version:, selected_books: [ second.id, first.id ])
    expect(parent.reload).to have_attributes(edit_version: 1, content_edited_at: nil)
    expect(parent.attached_books).to eq([ second, first ])

    edit_post(parent, "#stale", version:, selected_books: [ first.id ])
    expect(response).to redirect_to(classroom_jjaek_path(classroom, parent))
    follow_redirect!
    expect(response.body).to include(I18n.t("content_edit.conflict"))
    expect(parent.reload.attached_books).to eq([ second, first ])
    expect(parent.classroom_jjaek_tags.pluck(:name)).to eq([ "red" ])
    edit_post(parent, "Missing version", version: "")
    expect(parent.reload.content).to eq("A classroom post #red")

    comment = parent.comments.create!(user: teacher, content: "Original")
    comment_path = classroom_jjaek_comment_path(classroom, parent, comment)
    patch comment_path, params: { classroom_comment: { content: "New version", edit_version: 0 } }
    patch comment_path, params: { classroom_comment: { content: "Stale version", edit_version: 0 } }, headers: stream
    expect(response).to redirect_to(classroom_jjaek_path(classroom, parent, comments: "1", anchor: "classroom_comment_#{comment.id}"))
    expect(comment.reload).to have_attributes(content: "New version", edit_version: 1)
  end

  it "validates both bodies and keeps verified selections when a save fails" do
    sign_in teacher
    book = Book.create!(title: "Saved choice")
    expect { publish("a" * 201, selected_books: [ book.id ], headers: stream) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML(response.body).at_css("input[name='selected_books[]'][value='#{book.id}']")).to be_present

    expect {
      post classroom_jjaek_comments_path(classroom, classroom_post),
           params: { classroom_comment: { content: " " } }, headers: stream
    }.not_to change(ClassroomComment, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "stores up to five books in order, rejects duplicates and oversize selections, and clears explicitly" do
    sign_in teacher
    books = Array.new(6) { |index| Book.create!(title: "Attachment #{index}") }
    selection = books.first(5).reverse
    expect { publish("Five", selected_books: selection.map(&:id)) }.not_to change(BookshelfEntry, :count)
    parent = classroom.classroom_jjaeks.sole
    expect(parent.attached_books).to eq(selection)

    [ [ books.first.id, books.first.id ], books.map(&:id) ].each do |keys|
      expect {
        edit_post(parent, "Invalid", version: parent.edit_version, selected_books: keys)
      }.not_to change { parent.reload.classroom_jjaek_books.map(&:attributes) }
      expect(response).to have_http_status(:unprocessable_content)
      expect(parent.reload.content).to eq("Five")
    end

    edit_post(parent, "Clear", version: parent.edit_version, selected_books: [ "" ])
    expect(parent.reload.attached_books).to be_empty
  end

  it "issues student book selections without writes or shelf controls and binds external references to actor type and id" do
    login_student
    external = { title: "Remote choice", isbn: "9780140328721", url: "https://example.com/remote-choice" }
    allow(BookSearches::SearchService).to receive(:call).and_return(results: [ external ], meta: { is_end: false })
    selection_path = classroom_book_selection_path(classroom)
    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#jjaek-composer[data-selection-url='#{selection_path}'] [data-book-selection-open]")).to be_present
    expect(page.at_css("#book-selection-window[data-controller='book-selection']")).to be_present

    get selection_path, headers: { "Turbo-Frame" => "book_selection" }
    expect(Nokogiri::HTML(response.body).at_css("turbo-frame#book_selection form[action='#{selection_path}']")).to be_present

    search = { attachment: "1", query: "Remote", search_origin: classroom_path(classroom) }
    expect {
      get selection_path, params: search, headers: { "Turbo-Frame" => "book-selection-search-results" }
    }.not_to change { [ Book.count, ClassroomJjaek.count, StudentBookshelfEntry.count, BookshelfEntry.count ] }
    page = Nokogiri::HTML(response.body)
    result = page.at_css("#book-selection-search-results [data-book-selection-result]")
    form = result.at_css("form[action='#{selection_path}'][data-book-selection-form='add']")
    token = form.at_css("input[name='search_result_token']")["value"]
    expect(page.at_css("a[data-book-selection-navigation='true']")["href"])
      .to start_with("#{selection_path}?").and include("attachment=1", "page=2")
    expect(page.css("form[action='#{bookshelf_entries_path}'], form[action='#{classroom_student_bookshelf_entries_path(classroom)}']")).to be_empty

    revision = SecureRandom.uuid
    headers = stream.merge("X-Book-Selection-Revision" => revision)
    expect {
      post selection_path, params: search.merge(search_result_token: token), headers:
    }.not_to change { [ Book.count, ClassroomJjaek.count, StudentBookshelfEntry.count, BookshelfEntry.count ] }
    expect(response).to have_http_status(:ok)
    expect(response.headers["X-Book-Selection-Revision"]).to eq(revision)
    page = Nokogiri::HTML(response.body)
    key = page.at_css("turbo-stream[target='jjaek-attached-books'] [data-book-key]")["data-book-key"]
    expect(key).to start_with("result:")
    removal = page.at_css("turbo-stream[target='book-selection-selected-books'] form[data-book-selection-form='remove']")
    expect(removal.at_css("input[name='selection_key']")["value"]).to eq(key)

    expect {
      delete selection_path, params: search.merge(selected_books: [ key ], selection_key: key), headers:
    }.not_to change { [ Book.count, ClassroomJjaek.count, StudentBookshelfEntry.count, BookshelfEntry.count ] }
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("turbo-stream[target='jjaek-attached-books'] [data-book-key]")).to be_nil

    foreign_token = selection_for(User.new(id: student.id)).delete_prefix("result:")
    post selection_path, params: search.merge(search_result_token: foreign_token), headers: headers
    expect(response).to have_http_status(:unprocessable_content)

    [
      selection_for(User.new(id: student.id)),
      selection_for(create_student(classroom, 2)),
      key + "tampered"
    ].each do |invalid|
      expect { publish("Invalid", selected_books: [ invalid ]) }.not_to change { [ Book.count, ClassroomJjaek.count ] }
      expect(response).to have_http_status(:unprocessable_content)
    end

    sign_in teacher
    expect { publish("Wrong actor", selected_books: [ key ]) }.not_to change { [ Book.count, ClassroomJjaek.count ] }
    expect(response).to have_http_status(:unprocessable_content)
    login_student
    expect { publish("Remote", selected_books: [ key ]) }.to change(Book, :count).by(1)
    expect(classroom.classroom_jjaeks.sole.attached_books.sole.title).to eq("Remote choice")

    sign_in teacher
    expired = nil
    travel_to(31.minutes.ago) { expired = selection_for(teacher) }
    expect { publish("Expired", selected_books: [ expired ]) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "retains the existing limit and edit permission during temporary attachment changes" do
    login_student
    selection_path = classroom_book_selection_path(classroom)
    books = Array.new(6) { |index| Book.create!(title: "Attached book #{index}") }
    post selection_path, params: { selected_books: books.first(5).map(&:id), book_id: books.last.id }, headers: stream
    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.css("turbo-stream[target='jjaek-attached-books'] [data-book-key]").map { |row| row["data-book-key"] })
      .to eq(books.first(5).map { |book| book.id.to_s })

    post selection_path, params: { editing_jjaek_id: classroom_post.id, book_id: books.first.id }, headers: stream
    expect(response).to have_http_status(:forbidden)
    expect(classroom_post.reload.attached_books).to be_empty
  end

  it "rolls back the first imported book, content, tags, links, and edit version if a later attachment fails" do
    sign_in teacher
    parent = classroom_post
    book = Book.create!(title: "Retained book")
    parent.save_with_books!([ book ])
    version = parent.edit_version
    first = selection_for(teacher, title: "First import")
    second = selection_for(teacher, title: "Conflicting import", isbn: "9780306406157")
    expect {
      edit_post(parent, "#rolledback", version:, selected_books: [ first, second ])
    }.not_to change { [ Book.count, ClassroomJjaekBook.count ] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(parent.reload).to have_attributes(content: "A classroom post #red", edit_version: version)
    expect(parent.attached_books).to eq([ book ])
    expect(parent.classroom_jjaek_tags.pluck(:name)).to eq([ "red" ])
  end

  it "scopes hashtags to the current classroom and leaves general feeds, search, and tags isolated" do
    sign_in teacher
    parent = classroom_post
    book = Book.create!(title: "Shared catalog")
    parent.save_with_books!([ book ])
    classroom.classroom_jjaeks.create!(user: teacher, content: "Unrelated post")
    classroom.classroom_jjaeks.create!(user: teacher, content: "Classroom only #classroomsecret")
    other_classroom.classroom_jjaeks.create!(user: other_teacher, content: "Other classroom #red")
    personal = teacher.jjaeks.create!(content: "Existing public #red", visibility: :public_jjaek)
    group = Group.create!(group_admin: teacher, name: "Existing club", lifecycle_status: :active, group_type: :public_group)
    group_post = teacher.jjaeks.create!(group:, content: "Existing group #red", visibility: :public_jjaek)

    get classroom_path(classroom, tag: "RED")
    expect(feed_ids).to eq([ "classroom_jjaek_#{parent.id}" ])
    expect(response.body).to include(classroom_path(classroom, tag: "red"))
    expect(response.body).not_to include(personal.content, group_post.content)

    [ root_path, user_path(teacher), group_path(group), search_path(tag: "red"), discovery_path, book_path(book, tab: "jjaeks") ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("A classroom post", "classroom_jjaek_")
    end
    get search_path(tag: "red")
    expect(response.body).to include(personal.content.delete_suffix(" #red"), group_post.content.delete_suffix(" #red"))
    get search_path
    expect(response.body).not_to include("classroomsecret")
    expect(Tag.where(name: "classroomsecret")).to be_empty

    sign_in admin
    get content_admin_user_path(teacher)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("classroomsecret", "A classroom post")
  end

  it "denies access by ordinary users, unrelated teachers, an admin and anonymous requests" do
    parent = classroom_post
    reads = [
      classroom_path(classroom, tag: "red"),
      classroom_jjaek_path(classroom, parent),
      classroom_jjaek_comments_path(classroom, parent),
      classroom_book_selection_path(classroom, query: "Book")
    ]
    [ member, other_teacher, admin ].each do |actor|
      reads.each do |path|
        sign_in actor
        get path
        expect(response).to have_http_status(:not_found), "actor=#{actor.id}, path=#{path}, status=#{response.status}, location=#{response.location}"
      end
      sign_in actor
      post classroom_jjaek_like_path(classroom, parent), headers: stream
      expect(response).to have_http_status(:not_found)
    end
    sign_out admin
    get classroom_jjaek_path(classroom, parent)
    expect(response).to redirect_to(new_user_session_path)

    login_student(create_student(other_classroom, 1))
    get classroom_jjaek_path(classroom, parent)
    expect(response).to have_http_status(:not_found)
    get classroom_jjaek_path(other_classroom, parent)
    expect(response).to have_http_status(:not_found)
    get classroom_book_selection_path(classroom, query: "Book"), headers: { "Turbo-Frame" => "classroom_book_selection" }
    expect(response).to have_http_status(:not_found)
  end

  it "enforces student deactivation and operation suspension and closure on direct requests" do
    parent = classroom_post
    login_student
    Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!
    get classroom_path(classroom)
    expect(response).to redirect_to(public_student_login_path(student_login_token: classroom.student_login_token))

    sign_in teacher
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get classroom_path(classroom)
    expect(response.body).to include("Review")
    expect(response.body).not_to include("A classroom post")
    get classroom_jjaek_path(classroom, parent)
    expect(response).to have_http_status(:not_found)

    classroom.close_operation!(actor: teacher, reason: "Term over")
    get classroom_jjaek_path(classroom, parent)
    expect(response.body).to include("A classroom post")
    expect(response.body).not_to include(edit_classroom_jjaek_path(classroom, parent))
    publish("Closed", headers: stream)
    expect(response).to have_http_status(:forbidden)
    get classroom_book_selection_path(classroom)
    expect(response).to have_http_status(:forbidden)
    post classroom_book_selection_path(classroom), params: { book_id: Book.create!(title: "Blocked").id }, headers: stream
    expect(response).to have_http_status(:forbidden)
    get classrooms_path
    expect(feed_ids).to be_empty
  end

  it "pages both feeds by timestamp and id and reauthorizes every continuation" do
    sign_in teacher
    second_classroom = create_classroom(teacher, "Second room")
    time = Time.current
    posts = Array.new(23) do |index|
      classroom.classroom_jjaeks.create!(user: teacher, content: "Tagged #{index} #page", created_at: time)
    end.reverse
    newest = second_classroom.classroom_jjaeks.create!(user: teacher, content: "Latest #page", created_at: time)
    page_headers = stream.merge("X-Feed-Pagination" => "true")

    get classrooms_path
    expect(feed_ids).to eq([ newest, *posts.first(19) ].map { |record| "classroom_jjaek_#{record.id}" })
    index_next = Nokogiri::HTML(response.body).at_css("#feed-pagination a")["href"]
    get index_next, headers: page_headers
    expect(feed_ids).to eq(posts.last(4).map { |record| "classroom_jjaek_#{record.id}" })

    get classroom_path(classroom, tag: "page")
    expect(feed_ids).to eq(posts.first(20).map { |record| "classroom_jjaek_#{record.id}" })
    next_url = Nokogiri::HTML(response.body).at_css("#feed-pagination a")["href"]
    get next_url, headers: page_headers
    expect(feed_ids).to eq(posts.last(3).map { |record| "classroom_jjaek_#{record.id}" })
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")

    head next_url, headers: page_headers
    expect(response).to have_http_status(:ok)
    expect(response.body).to be_empty
    head classroom_path(classroom, cursor: "invalid")
    expect(response).to have_http_status(:bad_request)
    expect(response.body).to be_empty

    classroom.suspend_operation!(actor: admin, reason: "Review")
    get next_url, headers: page_headers
    expect(response).to have_http_status(:not_found)
    get index_next, headers: page_headers
    expect(feed_ids).to be_empty
  end
end
