require "rails_helper"

RSpec.describe "Private classroom notification inboxes", type: :request do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:replacement) { create_user("Replacement", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading classroom", description: "Read",
                      lifecycle_status: :active, approved_at: Time.current)
  end
  let(:student) { create_student(1, "Reader") }
  let(:peer) { create_student(2, "Classmate") }

  def create_user(name, **attributes)
    User.create!(name:, email: "private-inbox-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_student(number, name)
    classroom.students.create!(name:, student_number: number, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
  end

  def login_student(reader)
    post public_student_login_path(student_login_token: classroom.student_login_token),
         params: { student_id: reader.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(classroom))
  end

  def notify_post_from(teacher, content, **attributes)
    jjaek = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content:, **attributes)
    Notification.notify_once(recipient: student, actor: teacher, action: :classroom_private_jjaek_created, notifiable: jjaek)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  it "uses the same student inbox scope for paging, the unread badge, and marking read" do
    historical = Array.new(22) { |index| notify_post_from(teacher, "Former post #{index}", created_at: 1.day.ago) }
    classroom.update_column(:teacher_id, replacement.id)
    visible = Array.new(21) { |index| notify_post_from(replacement, "Current post #{index}", created_at: 2.days.ago) }
    comment = visible.first.notifiable.comments.create!(user: replacement, content: "Removed comment")
    removed_comment = Notification.notify_once(recipient: student, actor: replacement, action: :classroom_private_comment_created, notifiable: comment)
    comment.destroy!
    removed_post = notify_post_from(replacement, "Removed post")
    removed_post.notifiable.remove!
    peer_post = classroom.classroom_jjaeks.create!(user: replacement, target_student: peer, content: "For peer")
    peer_notification = Notification.notify_once(recipient: peer, actor: replacement, action: :classroom_private_jjaek_created, notifiable: peer_post)

    login_student(student)
    get classroom_path(classroom)
    expect(html.at_css("#notification-badge").text.strip).to eq("21")
    get notifications_path
    expect(html.css("article").size).to eq(20)
    expect(html.at_css("a[href='#{announcements_path}']")).to be_nil
    expect(html.text).not_to include(I18n.t("notifications.messages.classroom_private_jjaek_created_html", actor_name: teacher.name))
    expect(visible.map { |notification| notification.reload.read_at }).to all(be_present)
    expect([ *historical, removed_comment, removed_post, peer_notification ].map { |notification| notification.reload.read_at }).to all(be_nil)
    expect(html.at_css("#notification-badge")).to be_nil

    get notifications_path(page: 2)
    expect(html.css("article a").map { |link| link["href"] }).to eq([ classroom_jjaek_path(classroom, visible.first.notifiable) ])
    get classroom_jjaek_path(classroom, historical.first.notifiable)
    expect(response).to have_http_status(:not_found)
  end

  it "combines eligible teacher notifications with the User inbox and stops linking to inaccessible content after reassignment" do
    jjaek = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Question")
    comment = jjaek.comments.create!(student:, content: "Additional detail")
    incoming = Notification.notify_once(recipient: teacher, actor: student, action: :classroom_private_jjaek_created, notifiable: jjaek)
    reply = Notification.notify_once(recipient: teacher, actor: student, action: :classroom_private_comment_created, notifiable: comment)
    ordinary_post = replacement.jjaeks.create!(target_user: teacher, content: "General conversation")
    ordinary = Notification.notify_once(recipient: teacher, actor: replacement, action: :profile_jjaek_created, notifiable: ordinary_post)

    sign_in teacher
    get notifications_path
    expect(html.css("article").size).to eq(3)
    comment_link = classroom_jjaek_path(classroom, jjaek, comments: "1", anchor: "classroom_comment_#{comment.id}")
    expect(html.css("article a").map { |link| link["href"] }).to include(comment_link)
    thumbnails = html.css("article [data-notification-identity] .inline-block.align-middle > img.size-6")
    expect(thumbnails.map { |img| img["src"] }.join).to include("#{student.avatar_key}_128")
    expect(ordinary.reload.read_at).to be_present

    incoming.reload.update!(read_at: nil)
    reply.reload.update!(read_at: nil)
    classroom.update_column(:teacher_id, replacement.id)
    get notifications_path
    expect(html.css("article").size).to eq(1)
    expect(response.body).not_to include(comment_link)
    expect(incoming.reload.read_at).to be_nil
    expect(reply.reload.read_at).to be_nil
    get comment_link.split("#").first
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    get notifications_path
    expect(html.css("article")).to be_empty
    get classroom_jjaek_path(classroom, jjaek)
    expect(response).to have_http_status(:not_found)
  end

  it "removes the notification for a deleted Jjaek while preserving a surviving comment on its tombstone" do
    post_notification = notify_post_from(teacher, "Will be removed")
    jjaek = post_notification.notifiable
    comment = jjaek.comments.create!(user: teacher, content: "Surviving comment")
    comment_notification = Notification.notify_once(recipient: student, actor: teacher, action: :classroom_private_comment_created, notifiable: comment)
    jjaek.remove!

    login_student(student)
    get notifications_path
    expect(html.css("article").size).to eq(1)
    expect(html.text).to include(I18n.t("notifications.messages.classroom_private_comment_created_html", actor_name: teacher.name))
    expect(post_notification.reload.read_at).to be_nil
    expect(comment_notification.reload.read_at).to be_present
  end

  it "excludes suspended content from the teacher inbox and restores read access after closure" do
    jjaek = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Before suspension")
    notification = Notification.notify_once(recipient: teacher, actor: student, action: :classroom_private_jjaek_created, notifiable: jjaek)
    classroom.suspend_operation!(actor: create_user("Admin", global_admin: true), reason: "Review")
    sign_in teacher

    get notifications_path
    link = classroom_jjaek_path(classroom, jjaek)
    expect(html.css("article a").map { |card| card["href"] }).not_to include(link)
    expect(notification.reload.read_at).to be_nil

    classroom.close_operation!(actor: teacher, reason: "Term over")
    get notifications_path
    expect(html.css("article a").map { |card| card["href"] }).to include(link)
    expect(notification.reload.read_at).to be_present
    get link
    expect(response.body).to include("Before suspension")
  end
end
