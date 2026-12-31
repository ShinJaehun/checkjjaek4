require "rails_helper"

RSpec.describe "Classroom moderation notifications", type: :request do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:admin) { create_user("Administrator", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading Room", lifecycle_status: :active, approved_at: Time.current) }
  let(:student) { create_student(1, "Reader") }
  let(:peer) { create_student(2, "Classmate") }
  let(:jjaek) { classroom.classroom_jjaeks.create!(student:, content: "Student original text") }
  let(:comment) { jjaek.comments.create!(student:, content: "Student original comment") }

  def create_user(name, **attributes)
    User.create!(name:, email: "classroom-notice-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_student(student_number, name)
    classroom.students.create!(name:, student_number:, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
  end

  def login_student
    post public_student_login_path(student_login_token: classroom.student_login_token),
         params: { student_id: student.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(classroom))
  end

  def moderate(target, actor: teacher, restore: nil, reason: "other")
    Classrooms::ModerateContent.new(target, actor:, operation: restore ? "restore" : "hide",
                                   expected_action_id: restore&.id, public_reason: reason, internal_note: "Private audit memo").call!
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def card_with(message)
    page.css("article").find { |card| notification_text(card.at_css("a > p")) == message }
  end

  it "shows the audit-time reason and official identities for both kinds of moderation" do
    hide_post = moderate(jjaek, reason: "personal_information")
    hide_comment = moderate(comment, actor: admin)
    other_post = classroom.classroom_jjaeks.create!(student: peer, content: "Another student's post")
    other_notice = Notification.find_by!(notifiable: moderate(other_post))
    login_student

    post_path = classroom_jjaek_path(classroom, jjaek)
    comment_path = classroom_jjaek_path(classroom, jjaek, comments: "1", anchor: "classroom_comment_#{comment.id}")
    get notifications_path
    expect(page.css("article a").map { |link| link["href"] }).to contain_exactly(post_path, comment_path)
    get comment_path.split("#").first
    expect(response).to have_http_status(:ok)
    expect(page.at_css("#classroom_comment_#{comment.id}").text).to include(comment.content)

    moderate(jjaek, restore: hide_post, reason: "Post reviewed")
    moderate(comment, actor: admin, restore: hide_comment, reason: "Comment reviewed")
    get notifications_path

    readings = [
      [ "내 짹을 숨겼습니다.", post_path, I18n.t("jjaeks.moderation.reasons.personal_information"), false ],
      [ "내 짹을 복구했습니다.", post_path, "Post reviewed", false ],
      [ "시스템 관리자가 내 댓글을 숨겼습니다.", comment_path, I18n.t("jjaeks.moderation.reasons.other"), true ],
      [ "시스템 관리자가 내 댓글을 복구했습니다.", comment_path, "Comment reviewed", true ]
    ]
    readings.each do |message, path, reason, platform|
      card = card_with("#{classroom.name}에서 #{message}")
      expect(card.at_css("a")["href"]).to eq(path)
      expect(card.at_css("[data-notification-public-reason] p:last-child").text).to eq(reason)
      expect(card.at_css("[data-notification-identity] .size-6 [data-icon='users-round']")).to be_present
      expect(card.css("img").map { |image| image["src"].include?("system_admin_128") }).to eq(platform ? [ true ] : [])
      expect(card.text).not_to include(teacher.name, admin.name, "Private audit memo", jjaek.content, comment.content)
    end
    expect(page.css("article").size).to eq(4)
    expect(other_notice.reload.read_at).to be_nil

    I18n.with_locale(:en) { get notifications_path }
    expect(card_with("My Jjaek was hidden in #{classroom.name}.")).to be_present
    expect(card_with("In #{classroom.name}, System admin restored my comment.")).to be_present
  end

  it "keeps the classroom closure in the admin inbox and conceals the withdrawn teacher's identity" do
    admin
    teacher.update!(handle: "private_teacher_handle")
    original_name = teacher.name
    event = classroom.close_operation!(actor: teacher, reason: "Term ended")
    notice = Notification.find_by!(recipient: admin, notifiable: event)
    sign_in admin
    get notifications_path
    expect(card_with("#{original_name}님이 #{classroom.name}의 운영을 종료했습니다.")).to be_present

    Users::WithdrawAccount.new(teacher, current_password: "password123!").call!

    get notifications_path
    card = card_with("#{classroom.name}의 운영이 종료되었습니다.")
    expect(card.at_css("a")["href"]).to eq(admin_classroom_path(classroom))
    expect(card.at_css("[data-notification-public-reason]").text).to include("Term ended")
    expect(card.to_html).not_to include(original_name, "private_teacher_handle")
    expect(card.css("img")).to be_empty
    expect(notice.reload.actor).to be_withdrawn
  end

  it "keeps moderation notices in the student badge, pages, and read scope" do
    notices = Array.new(21) do |index|
      reply = jjaek.comments.create!(student:, content: "Public comment #{index}")
      Notification.find_by!(notifiable: moderate(reply))
    end
    login_student

    get classroom_path(classroom)
    expect(page.at_css("#notification-badge").text.strip).to eq("21")
    get notifications_path
    expect(page.css("article").size).to eq(20)
    expect(notices.map { |notice| notice.reload.read_at }).to all(be_present)
    expect(page.at_css("#notification-badge")).to be_nil

    get notifications_path(page: 2)
    anchor = "classroom_comment_#{notices.first.notifiable.target_id}"
    expect(page.css("article a").map { |link| link["href"] }).to eq([ classroom_jjaek_path(classroom, jjaek, comments: "1", anchor:) ])
  end

  it "keeps history after deletion and safely handles a missing comment or audit" do
    hide_post = moderate(jjaek)
    hide_comment = moderate(comment, actor: admin)
    jjaek.remove!
    login_student

    get notifications_path
    expect(page.css("article a").map { |link| link["href"] }).to eq([ classroom_path(classroom), classroom_path(classroom) ])
    expect(page.css("article [data-notification-identity]").map { |identity| identity.text.strip }).to eq([ "시스템 관리자" ])
    expect(card_with("교실에서 내 짹을 숨겼습니다.")).to be_present
    expect(card_with("시스템 관리자가 내 댓글을 숨겼습니다.")).to be_present
    expect(page.css("article [data-notification-public-reason]").size).to eq(2)

    comment.destroy!
    ModerationAction.where(id: hide_post.id).delete_all
    get notifications_path
    expect(page.css("article a").map { |link| link["href"] }).to eq([ notifications_path, notifications_path ])
    expect(card_with("운영 조치 알림입니다.")).to be_present
    expect(card_with("시스템 관리자가 내 댓글을 숨겼습니다.")).to be_present
    expect(Notification.where(notifiable: hide_comment).sole.read_at).to be_present
  end

  it "preserves only the former teacher's own notices without exposing an inaccessible classroom" do
    teacher_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher original")
    notice = Notification.find_by!(notifiable: moderate(teacher_post, actor: admin))
    other_notice = Notification.find_by!(notifiable: moderate(jjaek, actor: admin))
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private original")
    private_notice = Notification.notify_once(recipient: teacher, actor: student, notifiable: private_post,
                                              action: :classroom_private_jjaek_created)
    classroom.suspend_operation!(actor: admin, reason: "Review")
    sign_in teacher

    get notifications_path
    card = card_with("시스템 관리자가 내 짹을 숨겼습니다.")
    expect(card.at_css("a")["href"]).to eq(notifications_path)
    expect(card.text).not_to include(classroom.name, teacher_post.content)
    expect(notice.reload.read_at).to be_present
    expect(private_notice.reload.read_at).to be_nil

    classroom.close_operation!(actor: teacher, reason: "Term ended")
    get notifications_path
    post_path = classroom_jjaek_path(classroom, teacher_post)
    expect(page.css("article a").map { |link| link["href"] }).to include(post_path)
    expect(card_with("#{classroom.name}에서 시스템 관리자가 내 짹을 숨겼습니다.")).to be_present

    replacement = create_user("Replacement", teacher: true)
    classroom.update_column(:teacher_id, replacement.id)
    get notifications_path
    expect(card_with("시스템 관리자가 내 짹을 숨겼습니다.").at_css("a")["href"]).to eq(notifications_path)
    expect(card_with("#{classroom.name}에서 시스템 관리자가 내 짹을 숨겼습니다.")).to be_nil
    expect(other_notice.reload.read_at).to be_nil
    get post_path
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    get notifications_path
    expect(page.css("article")).to be_empty
  end

  it "keeps an inactive student's unread notice without granting access to the inbox" do
    notice = Notification.find_by!(notifiable: moderate(jjaek))
    login_student
    student.update!(active: false)

    get notifications_path
    expect(response).to redirect_to(public_student_login_path(student_login_token: classroom.student_login_token))
    expect(notice.reload.read_at).to be_nil
  end
end
