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

  def expect_classroom_message(card, message:, sender:, avatar:)
    expect(notification_text(card.at_css("a > p"))).to eq(message)
    classroom_identity, sender_identity = card.css("[data-notification-identity]")
    expect([ classroom_identity, sender_identity ].map { |node| notification_text(node) }).to eq([ classroom.name, sender.name ])
    expect(classroom_identity.at_css(".inline-block.align-middle > .size-6 [data-icon='users-round']")).to be_present
    expect(sender_identity.at_css(".inline-block.align-middle > img.size-6")["src"]).to include(avatar)
    expect(card.css("a").size).to eq(1)
    expect(card.at_css("a")["data-turbo-prefetch"]).to eq("false")
  end

  it "uses the same student inbox scope for paging, the unread badge, and marking read" do
    historical = Array.new(22) { |index| notify_post_from(teacher, "Former post #{index}", created_at: 1.day.ago) }
    classroom.update_columns(teacher_id: replacement.id, teacher_assignment_version: 2)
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
    expect(html.at_css("#notification-badge").text.strip).to eq("43")

    get notifications_path, headers: { "X-Sec-Purpose" => "prefetch" }
    expect(response).to have_http_status(:ok)
    expect(html.css("article").size).to eq(20)
    expect(html.at_css("#notification-badge").text.strip).to eq("43")
    expect([ *visible, *historical ].map { |notification| notification.reload.read_at }).to all(be_nil)

    get notifications_path
    expect(html.css("article").size).to eq(20)
    expect(html.at_css("a[href='#{announcements_path}']")).to be_nil
    expect(html.css("article").map { |card| notification_text(card) }.join).not_to include("#{teacher.name}님이")
    expect([ *visible, *historical ].map { |notification| notification.reload.read_at }).to all(be_present)
    expect([ removed_comment, removed_post, peer_notification ].map { |notification| notification.reload.read_at }).to all(be_nil)
    expect(html.at_css("#notification-badge")).to be_nil

    get notifications_path(page: 2)
    page_two = [ visible.first, *historical.last(19).reverse ]
    expect(html.css("article a").map { |link| link["href"] }).to eq(page_two.map { |notification| classroom_jjaek_path(classroom, notification.notifiable) })
    historical_link = html.css("article a").last["href"]
    get historical_link
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(historical.fetch(3).notifiable.content)
  end

  it "combines eligible teacher notifications with the User inbox and stops linking to inaccessible content after reassignment" do
    classroom.update!(name: "함께 읽는 <i data-injected> 교실")
    student.update!(name: "Reader <i data-injected>")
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
    [ [ classroom_jjaek_path(classroom, jjaek), "짹을 보냈습니다." ], [ comment_link, "댓글을 남겼습니다." ] ].each do |path, sentence|
      card = html.at_css("article a[href='#{path}']").parent
      expect_classroom_message(card, message: "#{classroom.name}에서 #{student.name}님이 내게 #{sentence}",
                               sender: student, avatar: "#{student.avatar_key}_128")
      expect(card.at_css("[data-injected]")).to be_nil
    end
    expect(ordinary.reload.read_at).to be_present

    reply.reload.update!(read_at: nil)
    original_notifications = [ incoming, reply ].map { |notification| notification.reload.attributes }
    classroom.update_columns(teacher_id: replacement.id, teacher_assignment_version: 2)
    get notifications_path
    expect(html.css("article").size).to eq(1)
    expect(html.css("article").text).not_to include(classroom.name, student.name)
    expect(response.body).not_to include(comment_link)
    expect([ incoming, reply ].map { |notification| notification.reload.attributes }).to eq(original_notifications)
    get comment_link.split("#").first
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    get notifications_path
    expect(html.css("article")).to be_empty
    get classroom_jjaek_path(classroom, jjaek)
    expect(response).to have_http_status(:not_found)

    classroom.update_columns(teacher_id: teacher.id, teacher_assignment_version: 3)
    sign_in teacher
    get notifications_path
    expect(html.css("article").size).to eq(1)
    expect(response.body).not_to include(comment_link, classroom_jjaek_path(classroom, jjaek))
    get comment_link.split("#").first
    expect(response).to have_http_status(:not_found)
    expect([ incoming, reply ].map { |notification| notification.reload.attributes }).to eq(original_notifications)
  end

  it "shows the classroom and the teacher's default avatar to students even when the teacher has uploaded an avatar" do
    File.open(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")) do |file|
      teacher.avatar.attach(io: file, filename: "teacher-avatar.png", content_type: "image/png")
    end
    expect(teacher.reload.avatar).to be_attached

    post_notification = notify_post_from(teacher, "For the student")
    jjaek = post_notification.notifiable
    comment = jjaek.comments.create!(user: teacher, content: "Additional detail")
    reply = Notification.notify_once(recipient: student, actor: teacher, action: :classroom_private_comment_created, notifiable: comment)
    login_student(student)

    get notifications_path

    avatar = format("user_profile_%02d_128", teacher.default_avatar_index)
    expect(html.css("article").size).to eq(2)
    comment_path = classroom_jjaek_path(classroom, jjaek, comments: "1", anchor: "classroom_comment_#{comment.id}")
    [ [ classroom_jjaek_path(classroom, jjaek), "짹을 보냈습니다." ], [ comment_path, "댓글을 남겼습니다." ] ].each do |path, sentence|
      card = html.at_css("article a[href='#{path}']").parent
      expect_classroom_message(card, message: "#{classroom.name}에서 #{teacher.name}님이 내게 #{sentence}", sender: teacher, avatar:)
    end
    expect([ post_notification, reply ].map { |notification| notification.reload.read_at }).to all(be_present)

    get classroom_teacher_profile_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(html.at_css("#profile-header img")["src"]).to include(format("user_profile_%02d_512", teacher.default_avatar_index))

    get user_avatar_image_path(teacher, size: 128)
    expect(response).to redirect_to(new_user_session_path)
    get user_path(teacher)
    expect(response).to redirect_to(new_user_session_path)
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
    expect(notification_text(html.at_css("article a > p"))).to eq("#{classroom.name}에서 #{teacher.name}님이 내게 댓글을 남겼습니다.")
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

  it "loads classroom and sender associations in batches for private Jjaek and comment cards" do
    sign_in teacher
    select_counts = []

    3.times do |index|
      post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Question #{index}")
      comment = post.comments.create!(student:, content: "Follow-up #{index}")
      Notification.notify_once(recipient: teacher, actor: student, action: :classroom_private_jjaek_created, notifiable: post)
      Notification.notify_once(recipient: teacher, actor: student, action: :classroom_private_comment_created, notifiable: comment)
      next if index == 1

      get notifications_path
      selects = []
      subscriber = ->(*args) do
        payload = args.last
        selects << payload[:sql] if payload[:name] != "SCHEMA" && payload[:sql].match?(/\A\s*SELECT\b/i)
      end
      ActiveRecord::Base.uncached do
        ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { get notifications_path }
      end
      select_counts << selects.size
      expect(html.css("article [data-notification-identity]").size).to eq(4 * (index + 1))
    end

    expect(select_counts.first).to be_positive
    expect(select_counts.last).to eq(select_counts.first)
  end
end
