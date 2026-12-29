require "rails_helper"

RSpec.describe "Classroom reading records and activity", type: :request do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:classroom) { create_classroom(teacher) }
  let(:student) { create_student(classroom, 1) }
  let(:peer) { create_student(classroom, 2) }
  let(:book) { Book.create!(title: "Reading novel") }
  let(:sticker) { StickerDefinition.create!(key: "classroom-reading-request", name: "Recommended") }
  let(:entry) { student.student_bookshelf_entries.create!(book:) }
  let(:detail_path) { classroom_book_path(classroom, book) }
  let(:profile_path) { classroom_student_profile_path(classroom, student) }
  let(:update_path) { classroom_student_bookshelf_entry_path(classroom, entry) }
  let(:json) { { "Accept" => "application/json" } }

  def create_user(name, **attributes)
    User.create!(name:, email: "classroom-reading-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher)
    Classroom.create!(teacher:, name: "Readers", description: "Read together", lifecycle_status: :active,
      approved_at: Time.current)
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

  def write_post(author, books: [ book ], room: classroom, **attributes)
    post = room.classroom_jjaeks.build(author.is_a?(Student) ? { student: author } : { user: author })
    post.assign_attributes(content: "Book discussion", **attributes)
    post.save_with_books!(books)
    post
  end

  it "offers the shared nil/default state and saves status and stickers as one change, including clearing both" do
    entry
    sticker
    login_student
    get detail_path
    form = page.at_css("#book-reading-dialog form[action='#{update_path}']")
    expect(form.css("input[name='bookshelf_entry[status]']").map { |input| input["value"] }).to eq([ "", *UserBook.statuses.keys ])
    expect(form.at_css("input[name='bookshelf_entry[status]'][checked]")["value"]).to eq("")
    expect(form.at_css("input[type=checkbox][value='#{sticker.id}']")).to be_present

    reading = { status: "reading", sticker_definition_ids: [ "", sticker.id ] }
    expect {
      patch update_path, params: { bookshelf_entry: reading }
    }.to change { entry.student_book_activities.bookshelf_entry_updated.count }.by(1)
    expect(response).to redirect_to(classroom_book_path(classroom, book, tab: "reading"))
    expect(entry.student_book.reload).to have_attributes(status: "reading", sticker_definition_ids: [ sticker.id ])
    expect(entry.student_book_activities.bookshelf_entry_updated.sole.metadata).to include(
      "from_status" => nil, "to_status" => "reading", "added_sticker_definition_ids" => [ sticker.id ],
      "added_sticker_names" => [ sticker.name ]
    )

    expect { patch update_path, params: { bookshelf_entry: reading }, headers: json }.not_to change(StudentBookActivity, :count)
    expect(response.parsed_body).to include("status" => "reading", "sticker_definition_ids" => [ sticker.id ])
    expect {
      patch update_path, params: { bookshelf_entry: { status: "", sticker_definition_ids: [ "" ] } }, headers: json
    }.to change { entry.student_book_activities.bookshelf_entry_updated.count }.by(1)
    expect(entry.student_book.reload).to have_attributes(status: nil, sticker_definition_ids: [])
    expect(entry.student_book_activities.bookshelf_entry_updated.recent.first.metadata).to include(
      "from_status" => "reading", "to_status" => nil, "removed_sticker_definition_ids" => [ sticker.id ]
    )
  end

  it "rejects a mixed invalid update atomically and returns the reading modal with its errors" do
    entry.student_book.update!(status: :wish)
    login_student

    expect {
      patch update_path, params: { bookshelf_entry: { status: "invalid", sticker_definition_ids: [ sticker.id ] } }
    }.not_to change(StudentBookActivity, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(page.at_css("[data-book-modal-auto-open-value='true'] #book-reading-dialog [role='alert']")).to be_present
    expect(entry.student_book.reload).to have_attributes(status: "wish", sticker_definition_ids: [])

    missing_id = StickerDefinition.maximum(:id).to_i + 1
    patch update_path, params: { bookshelf_entry: { status: "finished", sticker_definition_ids: [ sticker.id, missing_id ] } }, headers: json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to include("status" => "wish", "sticker_definition_ids" => [])
  end

  it "scopes reading edits to the active placement owner and keeps the saved record through a move" do
    entry
    shelf = student.student_bookshelves.create!(name: "Novels")
    login_student
    patch update_path, params: { bookshelf_entry: { status: "finished", sticker_definition_ids: [ sticker.id ] } }, headers: json
    expect(response).to have_http_status(:ok)
    patch move_classroom_student_bookshelf_entry_path(classroom, entry),
      params: { bookshelf_id: shelf.id, expected_bookshelf_id: student.default_bookshelf.id }, headers: json
    expect(response).to have_http_status(:ok)
    expect(entry.reload.student_book).to have_attributes(status: "finished", sticker_definition_ids: [ sticker.id ])

    login_student(peer)
    patch update_path, params: { bookshelf_entry: { status: "wish" } }, headers: json
    expect(response).to have_http_status(:not_found)
    get classroom_student_library_path(classroom, student, bookshelf_id: shelf.id)
    expect(page.at_css("[data-reading-status-row]").text).to include(I18n.t("bookshelf_entries.statuses.finished"))
    expect(page.at_css("[data-reading-stickers-row] [data-sticker-overflow-target='sticker']")).to be_present
    get detail_path
    expect(page.at_css("#book-reading-dialog")).to be_nil
    expect(entry.student_book.reload).to be_finished
  end

  it "blocks an existing student session from editing after deactivation or suspension" do
    entry
    login_student
    Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!
    patch update_path, params: { bookshelf_entry: { status: "finished" } }
    expect(response).to redirect_to(public_student_login_path(student_login_token: classroom.student_login_token))

    Classrooms::UpdateStudent.new(student.reload, actor: teacher).reactivate!
    login_student
    classroom.suspend_operation!(actor: create_user("Admin", global_admin: true), reason: "Review")
    patch update_path, params: { bookshelf_entry: { status: "finished" } }
    expect(response).to redirect_to(new_student_session_path)
    expect(entry.student_book.reload.status).to be_nil
    expect(entry.student_book_activities.bookshelf_entry_updated).to be_empty
  end

  it "mixes only current addition cards with readable profile posts across the shared cursor" do
    addition = entry.student_book_activities.sole
    addition.update!(created_at: 2.days.ago)
    entry.student_book.update!(status: :finished)
    change = StudentBookActivity.record_reading_change!(entry, previous_status: nil, previous_sticker_definition_ids: [])
    older_post = write_post(student, books: [], content: "Older post")
    older_post.update!(created_at: 3.days.ago)
    20.times { write_post(student, books: []) }
    private_post = write_post(student, target_user: teacher, content: "Teacher only")
    login_student(peer)
    get profile_path
    expect(page.css("#feed-items > article").size).to eq(20)
    expect(page.at_css("#classroom_jjaek_#{private_post.id}")).to be_nil
    next_url = page.at_css("#feed-pagination a")["href"]

    get next_url, headers: { "Accept" => "text/vnd.turbo-stream.html", "X-Feed-Pagination" => "true" }
    expect(response).to have_http_status(:ok)
    append = page.at_css("turbo-stream[action='append'][target='feed-items']")
    expect(append.css("article").map { |card| card["id"] }).to eq([ "student_book_activity_#{addition.id}", "classroom_jjaek_#{older_post.id}" ])
    expect(append.at_css("a[href^='#{detail_path}?']")).to be_present
    expect(append.at_css("#student_book_activity_#{change.id}")).to be_nil

    get classroom_path(classroom)
    expect(page.at_css("[id^='student_book_activity_']")).to be_nil
    entry.destroy!
    get profile_path
    get page.at_css("#feed-pagination a")["href"]
    expect(page.at_css("#student_book_activity_#{addition.id}")).to be_nil
    expect(addition.reload.student_bookshelf_entry_id).to be_nil
  end

  it "shows current badges on only a single-book student post with a visible current placement" do
    entry.student_book.update!(status: :finished, sticker_definition_ids: [ sticker.id ])
    single = write_post(student)
    multiple = write_post(student, books: [ book, Book.create!(title: "Another novel") ])
    teacher.bookshelf_entries.create!(book:).user_book.update!(status: :reading)
    teacher_post = write_post(teacher)
    login_student(peer)
    get classroom_path(classroom)

    expect(page.at_css("#classroom_jjaek_#{single.id} [data-current-reading-state]")).to be_present
    expect(page.at_css("#classroom_jjaek_#{single.id} a[href^='#{detail_path}?']")).to be_present
    [ multiple, teacher_post ].each do |post|
      expect(page.at_css("#classroom_jjaek_#{post.id} [data-current-reading-state]")).to be_nil
    end
    get classroom_jjaek_path(classroom, single)
    expect(page.at_css("[data-current-reading-state]")).to be_present

    entry.destroy!
    get classroom_jjaek_path(classroom, single)
    expect(page.at_css("[data-current-reading-state]")).to be_nil
  end

  it "shows only this book's classroom public posts and the three latest eligible activities" do
    public_post = write_post(student)
    private_post = write_post(student, target_user: teacher)
    write_post(student, books: [ Book.create!(title: "Different book") ])
    other_room = create_classroom(create_user("Other", teacher: true))
    foreign = create_student(other_room, 1)
    foreign_post = write_post(foreign, room: other_room)
    foreign_activity = foreign.student_bookshelf_entries.create!(book:).student_book_activities.sole
    inactive = create_student(classroom, 3)
    inactive_activity = inactive.student_bookshelf_entries.create!(book:).student_book_activities.sole
    inactive.update!(active: false)
    regular_post = teacher.jjaeks.create!(content: "Regular book discussion", visibility: :public_jjaek)
    expect(regular_post.update_attached_books(books: [ book ])).to be(true)
    peer_entry = peer.student_bookshelf_entries.create!(book:)
    peer_activity = peer_entry.student_book_activities.sole
    addition = entry.student_book_activities.sole
    recent_changes = %w[wish reading finished].map do |status|
      record = entry.student_book
      previous = record.status
      record.update!(status:)
      StudentBookActivity.record_reading_change!(entry, previous_status: previous, previous_sticker_definition_ids: [])
    end
    stamp = 1.hour.ago.change(usec: 0)
    (recent_changes + [ addition, peer_activity ]).each { |activity| activity.update!(created_at: stamp) }
    login_student
    get detail_path, params: { tab: "jjaeks" }
    expect(page.css("#book-timeline article").map { |card| card["id"] }).to eq([ "classroom_jjaek_#{public_post.id}" ])
    expect(response.body).not_to include("Regular book discussion", "classroom_jjaek_#{private_post.id}", "classroom_jjaek_#{foreign_post.id}")
    expect(page.css("[data-classroom-book-activity]").map { |card| card["id"] }).to eq(
      recent_changes.reverse.map { |activity| "classroom_book_activity_student_book_activity_#{activity.id}" }
    )
    [ foreign_activity, inactive_activity ].each do |activity|
      expect(page.at_css("#classroom_book_activity_student_book_activity_#{activity.id}")).to be_nil
    end

    [ foreign_activity, peer_activity, inactive_activity ].each { |activity| activity.update!(created_at: stamp + 1.minute) }
    peer_entry.destroy!
    sign_in create_user("Admin", global_admin: true)
    get detail_path
    expect(page.css("[data-classroom-book-activity]").map { |card| card["id"] }).to eq(
      [ inactive_activity, *recent_changes.reverse.first(2) ].map { |activity| "classroom_book_activity_student_book_activity_#{activity.id}" }
    )
  end

  it "publishes a classroom post from the book detail without registering the book or changing reading records" do
    login_student
    get detail_path
    publish_path = classroom_book_jjaeks_path(classroom, book)
    form = page.at_css("#book-jjaek-form form[action='#{publish_path}']")
    expect(form.at_css("input[name='selected_books[]'][value='#{book.id}']")).to be_present

    expect {
      post publish_path, params: { selected_books: [ "", book.id.to_s ], classroom_jjaek: { content: "Classroom review" } }
    }.not_to change { [ StudentBookshelfEntry.count, StudentBook.count, StudentBookActivity.count ] }
    expect(response).to redirect_to(classroom_book_path(classroom, book, tab: "jjaeks"))
    published = classroom.classroom_jjaeks.sole
    expect(published).not_to be_private_post
    expect(published.attached_books).to contain_exactly(book)

    expect {
      post publish_path, params: { selected_books: [ book.id.to_s ],
        classroom_jjaek: { content: "Forged recipient", target_user_id: teacher.id } }
    }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "keeps general book details and reading changes in the User domain" do
    entry.student_book.update!(status: :wish)
    public_post = write_post(student, content: "Classroom discussion")
    regular_entry = teacher.bookshelf_entries.create!(book:)
    sign_in teacher

    get book_path(book, tab: "reading")
    expect(page.at_css("#book-reading-dialog form[action='#{bookshelf_entry_path(regular_entry)}']")).to be_present
    expect(page.at_css("#classroom_jjaek_#{public_post.id}, #classroom-book-activities")).to be_nil
    expect(response.body).not_to include("Classroom discussion")

    expect {
      patch bookshelf_entry_path(regular_entry), params: { bookshelf_entry: { status: "reading" } }, headers: json
    }.to change(BookActivity, :count).by(1).and change(StudentBookActivity, :count).by(0)
    expect(response).to have_http_status(:ok)
    expect(regular_entry.user_book.reload).to be_reading
    expect(entry.student_book.reload).to be_wish
  end

  it "keeps ended classroom reading activity read-only for the current eligible teacher" do
    entry.student_book.update!(status: :reading, sticker_definitions: [ sticker ])
    classroom.close_operation!(actor: teacher, reason: "Term over")
    sign_in teacher
    get profile_path
    expect(page.at_css("#student_book_activity_#{entry.student_book_activities.sole.id}")).to be_present
    get detail_path
    expect(page.at_css("#book-reading-dialog, #book-jjaek-form")).to be_nil
    patch update_path, params: { bookshelf_entry: { status: "finished" } }, headers: json
    expect(response).to have_http_status(:forbidden)

    replacement = create_user("Replacement", teacher: true)
    classroom.update_column(:teacher_id, replacement.id)
    sign_in teacher
    [ detail_path, profile_path ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end

    sign_in replacement
    get detail_path
    expect(page.at_css("[data-classroom-book-activity]")).to be_present
    expect(entry.student_book.reload).to have_attributes(status: "reading", sticker_definition_ids: [ sticker.id ])
  end

  %i[active suspended inactive].each do |status|
    it "lets administrators read student libraries and activity without writing or reading private conversations in #{status} classrooms" do
      admin = create_user("Admin", global_admin: true)
      shelf = student.student_bookshelves.create!(name: "Class reading", color_key: "blue")
      entry.move_to_bookshelf!(shelf, expected_bookshelf_id: entry.student_bookshelf_id)
      addition = entry.student_book_activities.sole
      entry.student_book.update!(status: :reading, sticker_definitions: [ sticker ])
      change = StudentBookActivity.record_reading_change!(entry, previous_status: nil, previous_sticker_definition_ids: [])
      public_post = write_post(student, content: "Public book discussion")
      private_post = write_post(student, target_user: teacher, content: "Private book discussion")
      private_comment = private_post.comments.create!(user: teacher, content: "Private response")
      library_path = classroom_student_library_path(classroom, student)
      classroom.suspend_operation!(actor: admin, reason: "Review") if status == :suspended
      classroom.close_operation!(actor: teacher, reason: "Term over") if status == :inactive
      sign_in admin

      get profile_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("a[href='#{library_path}']")).to be_present
      expect(page.at_css("#student_book_activity_#{addition.id}")).to be_present
      expect(page.at_css("#student_book_activity_#{change.id}")).to be_nil
      expect(response.body).not_to include(private_post.content, private_comment.content)

      get library_path, params: { bookshelf_id: shelf.id }
      expect(response).to have_http_status(:ok)
      expect(page.text).to include(shelf.name, book.title)
      expect(page.at_css("#library-bookshelves [data-reading-status='reading']")).to be_present
      expect(page.at_css("#library-bookshelves [data-reading-sticker='#{sticker.key}']")).to be_present
      expect(page.at_css("[data-library-toolbar], [data-controller='bookshelf-entries-sort']")).to be_nil

      get detail_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("#classroom_jjaek_#{public_post.id} [data-current-reading-state] [data-reading-status='reading']")).to be_present
      expect(page.at_css("#classroom_jjaek_#{public_post.id} [data-reading-sticker='#{sticker.key}']")).to be_present
      expect(page.at_css("#classroom_book_activity_student_book_activity_#{change.id}").text).to include(sticker.name)
      expect(page.at_css("#book-my-reading, #book-reading-dialog, #book-jjaek-form")).to be_nil
      expect(response.body).not_to include(private_post.content, private_comment.content)

      [ classroom_jjaek_path(classroom, private_post), classroom_jjaek_comments_path(classroom, private_post) ].each do |path|
        get path
        expect(response).to have_http_status(:not_found)
      end
      expect {
        patch update_path, params: { bookshelf_entry: { status: "finished", sticker_definition_ids: [] } }, headers: json
      }.not_to change(StudentBookActivity, :count)
      expect(response).to have_http_status(:not_found)
      expect(entry.student_book.reload).to have_attributes(status: "reading", sticker_definition_ids: [ sticker.id ])
    end
  end
end
