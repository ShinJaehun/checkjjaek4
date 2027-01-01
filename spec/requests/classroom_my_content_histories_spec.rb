require "rails_helper"

RSpec.describe "My classroom content history", type: :request do
  let(:teacher) { create_teacher("Teacher") }
  let(:replacement) { create_teacher("Replacement") }
  let(:classroom) { create_classroom(teacher, "Readers") }
  let(:student) { create_student(classroom, 1) }
  let(:history_path) { classroom_my_content_history_path(classroom) }

  def create_teacher(name)
    User.create!(name:, email: "classroom-history-#{name.downcase}@example.com", password: "password123!", teacher: true)
  end

  def create_classroom(teacher, name)
    Classroom.create!(teacher:, name:, lifecycle_status: :active, approved_at: Time.current)
  end

  def create_student(room, number)
    room.students.create!(name: "Reader #{number}", student_number: number, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0031")
  end

  def login_student(browser = self, reader: student)
    browser.post public_student_login_path(student_login_token: reader.classroom.student_login_token),
                 params: { student_id: reader.id, student_pin: "0031" }
    expect(browser.response).to have_http_status(:see_other)
    expect(browser.response.location).to eq("#{browser.request.base_url}#{classroom_path(reader.classroom)}")
  end

  def history_ids
    Nokogiri::HTML(response.body).css("table tbody tr").map { |row| row["id"] }
  end

  it "lists the teacher's own posts and comments in this classroom and links to the readable sources" do
    other_classroom = create_classroom(teacher, "Other readers")
    other_post = other_classroom.classroom_jjaeks.create!(user: teacher, content: "Other classroom post")
    other_post.comments.create!(user: teacher, content: "Other classroom comment")
    student_post = classroom.classroom_jjaeks.create!(student:, content: "Student post")
    public_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher public post", created_at: 2.days.ago)
    public_post.comments.create!(student:, content: "Someone else's reply")
    private_post = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Teacher private post", created_at: 1.day.ago)
    removed = classroom.classroom_jjaeks.create!(user: teacher, content: "Removed post")
    removed.comments.create!(student:, content: "Earlier reply")
    removed.remove!
    comment = student_post.comments.create!(user: teacher, content: "Teacher comment")
    sign_in teacher

    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-classroom-title-card] + div a[href='#{history_path}']")).to be_present
    get history_path
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}", "history_classroom_jjaek_#{private_post.id}", "history_classroom_jjaek_#{public_post.id}" ])
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[data-back-link][href='#{classroom_path(classroom)}']")).to be_present
    profile = page.at_css("header a[href='#{classroom_teacher_profile_path(classroom)}']")
    expect(profile.text).to include(teacher.name)
    expect(profile.at_css("img")).to be_present
    expect(page.at_css("nav a[href='#{classroom_my_content_history_path(classroom, content: 'jjaeks')}']").text.strip).to eq("교실짹")
    [ public_post, private_post ].each do |post|
      badge = page.at_css("tr#history_classroom_jjaek_#{post.id} [data-field='kind'] [data-activity-kind='classroom_general']")
      expect(badge.text.strip).to eq("교실짹")
      expect(badge["class"].split).to include("bg-orange-100", "text-orange-700")
    end
    expect(page.at_css("tr#history_classroom_jjaek_#{private_post.id} a")["href"]).to eq(classroom_jjaek_path(classroom, private_post))
    audience = page.at_css("tr#history_classroom_jjaek_#{private_post.id} [data-field='audience']")
    expect(audience.element_children.map { |element| element.text.strip }).to eq([ "비공개", "#{student.name}에게" ])
    row = page.at_css("tr#history_classroom_comment_#{comment.id}")
    expect(row.at_css("[data-field='kind'] [data-activity-kind='comments']").text.strip).to eq("댓글")
    expect(row.at_css("[data-field='status']").text.strip).to eq("정상")
    expect(row.at_css("[data-field='source'] a[href='#{classroom_student_profile_path(classroom, student)}']").text).to eq(student.name)
    expect(row.at_css("[data-field='source'] a[href='#{classroom_jjaek_path(classroom, student_post)}']").text).to eq(student_post.content)
    expect(row.at_css("a[href='#{classroom_jjaek_path(classroom, student_post, comments: '1', anchor: "classroom_comment_#{comment.id}")}']")).to be_present
    expect(page.text).not_to include("Other classroom post", "Other classroom comment", "Someone else's reply", "Earlier reply")
  end

  it "lists only the student's own readable posts and comments before and after a teacher change" do
    peer = create_student(classroom, 2)
    outsider = create_student(create_classroom(replacement, "Other readers"), 1)
    classroom.classroom_jjaeks.create!(student: peer, content: "Peer public post")
    received = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Received private reply")
    public_post = classroom.classroom_jjaeks.create!(student:, content: "My public post", created_at: 2.days.ago)
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "My private note", created_at: 1.day.ago)
    comment = received.comments.create!(student:, content: "My private comment")
    removed = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "My deleted private note")
    removed.comments.create!(user: teacher, content: "A preserved reply")
    removed.remove!
    login_student

    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-classroom-title-card] + div a[href='#{history_path}']")).to be_present
    get history_path
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}", "history_classroom_jjaek_#{private_post.id}", "history_classroom_jjaek_#{public_post.id}" ])
    page = Nokogiri::HTML(response.body)
    profile = page.at_css("header a[href='#{classroom_student_profile_path(classroom, student)}']")
    expect(profile.text).to include(student.name)
    expect(profile.at_css("img")["src"]).to include(student.avatar_key)
    audience = page.at_css("tr#history_classroom_comment_#{comment.id} [data-field='audience']")
    expect(audience.element_children.map { |element| element.text.strip }).to eq([ "비공개", "#{student.name}에게" ])
    expect(audience.at_css("[data-activity-kind='private']")).to be_present
    expect(audience.css("img, svg, a")).to be_empty
    expect(response.body).not_to include("Peer public post")
    get history_path, params: { status: "deleted" }
    expect(history_ids).to eq([ "history_classroom_jjaek_#{removed.id}" ])

    classroom.update_columns(teacher_id: replacement.id, teacher_assignment_version: 2)
    get history_path
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}", "history_classroom_jjaek_#{private_post.id}", "history_classroom_jjaek_#{public_post.id}" ])
    expect(response.body).to include(private_post.content, comment.content, received.content)
    past_row = Nokogiri::HTML(response.body).at_css("tr#history_classroom_comment_#{comment.id}")
    expect(past_row.at_css("[data-field='audience']").text).to include(I18n.t("classroom_feed.past_private_read_only"))
    get history_path, params: { content: "comments", status: "active", q: comment.content }
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}" ])
    get history_path, params: { status: "deleted" }
    expect(history_ids).to eq([ "history_classroom_jjaek_#{removed.id}" ])

    login_student(reader: outsider)
    get history_path
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    get history_path
    expect(response).to have_http_status(:not_found)
    sign_in replacement
    get history_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("my_content_history.classroom_empty"))
    expect(history_ids).to be_empty
  end

  it "keeps an accessible comment on a deleted post without showing the source text or author" do
    post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Removed original content")
    comment = post.comments.create!(user: teacher, content: "My remaining reply")
    post.remove!
    sign_in teacher
    get history_path

    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}" ])
    row = Nokogiri::HTML(response.body).at_css("tr#history_classroom_comment_#{comment.id}")
    expect(row.text).to include(comment.content, I18n.t("jjaeks.labels.deleted"))
    expect(row.text).not_to include(student.name, "Removed original content")
    expect(row.at_css("[data-field='source'] a")).to be_nil
    expect(row.at_css("[data-field='status']").text.strip).to eq("정상")
  end

  it "blocks a suspended classroom and provides closed history only to the current teacher with read-only links" do
    post_record = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Past private post")
    student_browser = ActionDispatch::Integration::Session.new(Rails.application)
    login_student(student_browser)
    sign_in teacher
    get history_path
    expect(response).to have_http_status(:ok)

    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    get history_path
    expect(response).to have_http_status(:not_found)
    student_browser.get history_path
    expect(student_browser.response).to have_http_status(:see_other)
    expect(student_browser.response.location).to eq("#{student_browser.request.base_url}#{new_student_session_path}")

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    get classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{history_path}']")).to be_present
    get history_path
    expect(history_ids).to eq([ "history_classroom_jjaek_#{post_record.id}" ])
    get classroom_jjaek_path(classroom, post_record)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{edit_classroom_jjaek_path(classroom, post_record)}']")).to be_nil
    patch classroom_jjaek_path(classroom, post_record), params: { classroom_jjaek: { content: "Blocked", edit_version: 0 } }
    expect(response).to have_http_status(:forbidden)
    expect(post_record.reload.content).to eq("Past private post")
    student_browser.get history_path
    expect(student_browser.response).to have_http_status(:redirect)
    expect(student_browser.response.location).to eq("#{student_browser.request.base_url}#{new_user_session_path}")
  end

  it "combines type, body search, status and sort inside the classroom and author scope" do
    parent = classroom.classroom_jjaeks.create!(student:, content: "Original source only")
    earlier = parent.comments.create!(user: teacher, content: "Focus earlier", created_at: 2.days.ago)
    later = parent.comments.create!(user: teacher, content: "Focus later", created_at: 1.day.ago)
    parent.comments.create!(student:, content: "Focus by a different author")
    own_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Focus post")
    parent.comments.create!(user: teacher, content: "Unrelated comment")
    other_room = create_classroom(teacher, "Second classroom")
    other_post = other_room.classroom_jjaeks.create!(user: teacher, content: "Focus other classroom")
    other_post.comments.create!(user: teacher, content: "Focus comment in another classroom")
    sign_in teacher

    get history_path, params: { content: "comments", q: " fOcUs ", status: "active", sort: "oldest" }
    expect(history_ids).to eq([ "history_classroom_comment_#{earlier.id}", "history_classroom_comment_#{later.id}" ])
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("input[name='q']")["value"]).to eq("fOcUs")
    expect(page.at_css("select[name='status'] option[selected]")["value"]).to eq("active")
    expect(page.at_css("select[name='sort'] option[selected]")["value"]).to eq("oldest")
    expect(page.css("a[href='#{history_path}']").map(&:text)).to include("조건 초기화")

    get history_path, params: { content: "jjaeks", q: "Focus", status: "active" }
    expect(history_ids).to eq([ "history_classroom_jjaek_#{own_post.id}" ])

    get history_path, params: { content: "comments", q: parent.content }
    expect(history_ids).to be_empty
  end

  it "filters readable tombstones without exposing deleted content in any filter" do
    preserved = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Private original before deletion")
    comment = preserved.comments.create!(user: teacher, content: "A remaining comment")
    preserved.comments.create!(user: teacher, content: "Transient comment").destroy!
    preserved.remove!
    removed = classroom.classroom_jjaeks.create!(user: teacher, content: "Permanently removed post")
    removed.remove!
    sign_in teacher

    get history_path, params: { status: "deleted" }
    expect(history_ids).to eq([ "history_classroom_jjaek_#{preserved.id}" ])
    row = Nokogiri::HTML(response.body).at_css("tr#history_classroom_jjaek_#{preserved.id}")
    expect(row.at_css("[data-field='status']").text.strip).to eq("삭제됨")
    expect(row.text).not_to include("Private original before deletion", student.name, comment.content)
    expect(row.at_css("a[href='#{classroom_jjaek_path(classroom, preserved)}']")).to be_present

    get history_path, params: { status: "deleted", q: "Private original" }
    expect(history_ids).to be_empty
    get history_path, params: { status: "deleted", content: "comments" }
    expect(history_ids).to be_empty
    get history_path, params: { status: "active" }
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}" ])
    get history_path, params: { status: "hidden" }
    expect(history_ids).to be_empty
    expect(Nokogiri::HTML(response.body).at_css("select[name='status'] option[value='hidden'][selected]")).to be_present
  end

  it "lists and searches the writer's hidden posts and comments while omitting another writer's hidden parent" do
    admin = User.create!(name: "Admin", email: "classroom-history-admin@example.com", password: "password123!", global_admin: true)
    peer = create_student(classroom, 2)
    own_post = classroom.classroom_jjaeks.create!(student:, content: "My hidden post")
    parent = classroom.classroom_jjaeks.create!(student: peer, content: "Peer hidden parent")
    own_comment = parent.comments.create!(student:, content: "My hidden reply")
    private_post = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Teacher private conversation")
    private_reply = private_post.comments.create!(student:, content: "My readable private reply")
    [ own_post, parent, own_comment ].each do |target|
      Classrooms::ModerateContent.new(target, actor: admin, operation: "hide", public_reason: "other").call!
    end
    login_student

    get history_path, params: { status: "hidden" }
    expect(history_ids).to contain_exactly("history_classroom_jjaek_#{own_post.id}", "history_classroom_comment_#{own_comment.id}")
    expect(response.body).to include(own_post.content, own_comment.content)
    expect(response.body).not_to include(parent.content, private_reply.content)
    get history_path, params: { status: "hidden", content: "comments", q: own_comment.content }
    expect(history_ids).to eq([ "history_classroom_comment_#{own_comment.id}" ])
    get history_path, params: { status: "hidden", q: parent.content }
    expect(history_ids).to be_empty
    get history_path, params: { status: "active" }
    expect(history_ids).to eq([ "history_classroom_comment_#{private_reply.id}" ])
    get history_path
    expect(history_ids).to contain_exactly("history_classroom_jjaek_#{own_post.id}",
      "history_classroom_comment_#{own_comment.id}", "history_classroom_comment_#{private_reply.id}")

    get classroom_jjaek_path(classroom, parent, comments: "1")
    expect(response.body).to include(own_comment.content)
    expect(response.body).not_to include(parent.content)
    expect { delete classroom_jjaek_comment_path(classroom, parent, own_comment) }.to change(ClassroomComment, :count).by(-1)
    expect { delete classroom_jjaek_path(classroom, own_post) }.to change(ClassroomJjaek, :count).by(-1)
  end

  it "omits another writer's hidden parent from the teacher's history even when the detail allows the original" do
    parent = classroom.classroom_jjaeks.create!(student:, content: "Classroom-hidden parent body")
    reply = parent.comments.create!(user: teacher, content: "My intact classroom reply")
    Classrooms::ModerateContent.new(parent, actor: teacher, operation: "hide", public_reason: "other").call!
    sign_in teacher

    get history_path, params: { status: "active" }
    expect(history_ids).to eq([ "history_classroom_comment_#{reply.id}" ])
    expect(response.body).to include(reply.content)
    expect(response.body).not_to include(parent.content)

    get classroom_jjaek_path(classroom, parent, comments: "1")
    expect(response.body).to include(parent.content, reply.content)
  end

  it "paginates qualifying posts and comments together and retains active filters" do
    older = classroom.classroom_jjaeks.create!(user: teacher, content: "First post", created_at: 2.days.ago)
    (Admin::InventoryPage::PER_PAGE - 1).times do |index|
      classroom.classroom_jjaeks.create!(user: teacher, content: "Recent post #{index}", created_at: 1.day.ago)
    end
    comment = older.comments.create!(user: teacher, content: "Most recent post comment")
    sign_in teacher
    get history_path
    page = Nokogiri::HTML(response.body)
    expect(history_ids.size).to eq(Admin::InventoryPage::PER_PAGE)
    expect(history_ids.first).to eq("history_classroom_comment_#{comment.id}")
    expect(page.at_css("a[href='#{classroom_my_content_history_path(classroom, page: 2)}']")).to be_present

    get history_path, params: { page: 2 }
    expect(history_ids).to eq([ "history_classroom_jjaek_#{older.id}" ])

    filters = { q: "post", status: "active", sort: "oldest" }
    get history_path, params: filters
    expect(history_ids.first).to eq("history_classroom_jjaek_#{older.id}")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{classroom_my_content_history_path(classroom, filters.merge(page: 2))}']")).to be_present
    get history_path, params: filters.merge(page: 2)
    expect(history_ids).to eq([ "history_classroom_comment_#{comment.id}" ])
  end
end
