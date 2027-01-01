require "rails_helper"

RSpec.describe "Classroom operations", type: :request do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-request-teacher@example.com", password: "password123!", teacher: true) }
  let(:other) { User.create!(name: "Other teacher", email: "classroom-request-other@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-request-admin@example.com", password: "password123!", global_admin: true) }

  def apply_classroom(name: "Reading classroom")
    Classrooms::Apply.new(Classroom.new(name:, description: "Private application purpose"), actor: teacher).call!
  end

  def change_classroom(classroom, operation, actor: admin, reason: nil)
    Classrooms::ChangeLifecycle.new(
      classroom, actor:, operation:, reason:, expected_event_id: classroom.lifecycle_events.maximum(:id)
    ).call!
  end

  def submit_operation(path, classroom, operation, reason: nil)
    post path, params: {
      operation:, expected_event_id: classroom.lifecycle_events.maximum(:id),
      classroom_operation: { reason: }
    }
  end

  def deliver_classroom_notices(recipient, *events)
    events.each do |event|
      Notification.notify_once(recipient:, actor: event.actor, action: "classroom_#{event.event_type}", notifiable: event)
    end
  end

  it "shows application, approval and management through the normal teacher and administrator routes" do
    sign_in teacher
    get classrooms_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main h1").text).to eq("교실")
    expect(page.at_css("main h1").ancestors("section").first.at_css("a[href='#{new_classroom_path}']")).to be_present
    expect(page.at_css("#classroom-list h2").text).to eq("교실 목록")
    expect(page.at_css("#classroom-list").text).to include(I18n.t("classrooms.empty"))
    expect(page.at_css("#classroom-news h2").text).to eq("교실 소식")
    expect(page.at_css("#classroom-news").text).to include(I18n.t("classrooms.index.empty_news"))
    get new_classroom_path
    expect(response).to have_http_status(:ok)

    expect {
      post classrooms_path, params: { classroom: {
        name: "Reading classroom", description: "Introduction",
        brand_color: "teal", teacher_id: other.id, lifecycle_status: "active"
      } }
    }.to change(Classroom, :count).by(1)
    classroom = teacher.taught_classrooms.sole
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom).to be_pending_approval
    expect(classroom.brand_color).to eq("teal")

    get classrooms_path
    page = Nokogiri::HTML(response.body)
    classroom_card = page.at_css("#classroom-list article")
    expect(classroom_card.at_css("h3 a[href='#{classroom_path(classroom)}']").text).to eq(classroom.name)
    expect(classroom_card.text).to include(I18n.t("classrooms.statuses.pending_approval"))
    expect(page.at_css("#classroom-news").text).to include(I18n.t("classrooms.index.empty_news"))

    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("신청 취소")
    nav = Nokogiri::HTML(response.body).at_css("nav[aria-label='#{I18n.t('classrooms.actions.manage')}']")
    expect(nav.css("a").map { |link| link["href"] }).to eq([ edit_classroom_path(classroom) ])
    sign_in other
    get classroom_path(classroom)
    expect(response).to have_http_status(:not_found)
    get admin_classrooms_path
    expect(response).to redirect_to(root_path)

    sign_in admin
    get admin_classrooms_path, params: { status: "pending_approval" }
    expect(response).to have_http_status(:ok)
    inventory = Nokogiri::HTML(response.body)
    expect(inventory.at_css("#admin_classroom_inventory_controls select[name='status'] option[selected]")["value"]).to eq("pending_approval")
    expect(inventory.at_css("#admin_classroom_inventory_controls a[href='#{admin_classrooms_path}']")).to be_present
    row = inventory.at_css("#admin_classroom_inventory_table #classroom_#{classroom.id}")
    expect(row.at_css("[data-field='classroom-name']").text).to include(classroom.name.truncate(15), I18n.t("classrooms.statuses.pending_approval"))
    expect(row.at_css("[data-field='teacher'] img")["alt"]).to eq(teacher.name)
    expect(row.at_css("[data-field='teacher'] a[href='#{user_path(teacher)}']").text).to eq(teacher.name)
    expect(row.at_css("time")["datetime"]).to eq(classroom.created_at.iso8601)
    card = inventory.at_css("#admin_inventory_card_classroom_#{classroom.id}")
    expect(card.at_css("[data-field='teacher'] a[href='#{user_path(teacher)}']").text).to eq(teacher.name)
    detail_path = admin_classroom_path(classroom, inventory: { status: "pending_approval" })
    expect(card.at_css("[data-field='actions'] a")["href"]).to eq(detail_path)
    expect(row.at_css("[data-field='actions'] a")["href"]).to eq(detail_path)

    get admin_classroom_path(classroom)
    expect(response.body).to include("Introduction", "개설 승인", "개설 거절")
    detail = Nokogiri::HTML(response.body)
    expect(detail.at_css("#admin_classroom_identity a[href='#{classroom_students_path(classroom)}']")).to be_nil
    operations = detail.at_css("#classroom_operation_moderation")
    expect(operations.at_css("h2").text).to eq("운영 관리")
    expect(operations.css("a").map { |link| link["href"] }).to eq(
      %i[approve reject].map { |operation| new_admin_classroom_operation_path(classroom, operation:) }
    )
    get new_admin_classroom_operation_path(classroom, operation: :approve)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Introduction")
    expect {
      submit_operation(admin_classroom_operations_path(classroom), classroom, :approve)
    }.to change(ClassroomLifecycleEvent, :count).by(1)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.reload).to be_active
    expect(classroom.approved_at).to be_present
  end

  it "summarizes active students and the latest public activity per classroom in the admin table and cards" do
    classroom = Classroom.create!(teacher:, name: "Recent comment", lifecycle_status: :active, approved_at: 1.day.ago)
    newer_post_classroom = Classroom.create!(teacher:, name: "Recent post", lifecycle_status: :active, approved_at: 1.day.ago)
    private_only_classroom = Classroom.create!(teacher:, name: "Private only", lifecycle_status: :active, approved_at: 1.day.ago)
    student, _peer, inactive = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: %w[Reader Peer Former]).call!
    Classrooms::UpdateStudent.new(inactive, actor: teacher).deactivate!

    public_post = classroom.classroom_jjaeks.create!(student:, content: "Public classroom post", created_at: 5.hours.ago)
    public_comment = public_post.comments.create!(user: teacher, content: "Public classroom reply", created_at: 3.hours.ago)
    private_post = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Private teacher message", created_at: 2.hours.ago)
    private_comment = private_post.comments.create!(student:, content: "Private student reply", created_at: 1.hour.ago)
    latest_post = newer_post_classroom.classroom_jjaeks.create!(user: teacher, content: "Recent public post", created_at: 2.hours.ago)
    older_post = newer_post_classroom.classroom_jjaeks.create!(user: teacher, content: "Earlier public post", created_at: 5.hours.ago)
    older_post.comments.create!(user: teacher, content: "Earlier public reply", created_at: 4.hours.ago)

    recipient = Classrooms::RegisterStudents.new(private_only_classroom, actor: teacher, names: [ "Another reader" ]).call!.sole
    student_message = private_only_classroom.classroom_jjaeks.create!(student: recipient, target_user: teacher, content: "Private student message")
    teacher_reply = student_message.comments.create!(user: teacher, content: "Private teacher reply")

    sign_in admin
    get admin_classrooms_path
    expect(response).to have_http_status(:ok)
    inventory = Nokogiri::HTML(response.body)
    [ [ classroom, 2, public_comment, "comments" ], [ newer_post_classroom, 0, latest_post, "classroom_general" ],
      [ private_only_classroom, 1, nil, nil ] ].each do |room, count, latest, kind|
      entries = inventory.css("#classroom_#{room.id}, #admin_inventory_card_classroom_#{room.id}")
      expect(entries.size).to eq(2)
      entries.each do |entry|
        expect(entry.at_css("[data-field='active-student-count']").text.strip).to eq(count.to_s)
        activity = entry.at_css("[data-field='latest-activity']")
        expect(activity.at_css("a")).to be_nil
        if latest
          badge = activity.at_css("[data-activity-kind='#{kind}']")
          expect(badge.text.strip).to eq(I18n.t("admin.user_content.kinds.#{kind}"))
          expect(badge["class"].split).to include("bg-orange-100", "text-orange-700") if kind == "classroom_general"
          expect(activity.at_css("time")["datetime"]).to eq(latest.created_at.iso8601)
        else
          expect(activity.text.strip).to eq("-")
        end
      end
    end
    expect(response.body).not_to include(public_post.content, public_comment.content, private_post.content,
                                         private_comment.content, student_message.content, teacher_reply.content)
    get classroom_jjaek_path(classroom, public_post, comments: "1")
    expect(response).to have_http_status(:ok)
    detail = Nokogiri::HTML(response.body)
    expect(detail.at_css("#classroom_jjaek_#{public_post.id}").text).to include(public_post.content, public_comment.content)
    expect(response.body).not_to include(private_post.content, private_comment.content)
    [ classroom_jjaek_path(classroom, private_post), classroom_jjaek_comments_path(classroom, private_post) ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it "combines classroom name, status, sort and page size and preserves the filters on the next page" do
    base_time = Time.zone.local(2026, 1, 1, 12)
    rooms = (1..51).map do |index|
      Classroom.create!(teacher:, name: "Classroom % #{format('%02d', 52 - index)}", created_at: base_time + index.minutes)
    end
    Classroom.create!(teacher:, name: "Classroom X", created_at: base_time)
    rejected = Classroom.create!(teacher:, name: "Classroom % Z", lifecycle_status: :rejected, created_at: base_time + 1.day)
    sign_in admin

    filters = { q: "classroom %", status: "pending_approval", sort: "oldest", per_page: 50 }
    get admin_classrooms_path, params: filters
    expect(response).to have_http_status(:ok)
    inventory = Nokogiri::HTML(response.body)
    expect(inventory.css("#admin_classroom_inventory_table tbody tr").map { |row| row["id"] }).to eq(
      rooms.first(50).map { |room| "classroom_#{room.id}" }
    )
    controls = inventory.at_css("#admin_classroom_inventory_controls")
    expect(controls.at_css("input[name='q']")["value"]).to eq("classroom %")
    expect(controls.at_css("select[name='status'] option[selected]")["value"]).to eq("pending_approval")
    expect(controls.at_css("select[name='sort'] option[selected]")["value"]).to eq("oldest")
    expect(controls.css("select[name='per_page'] option").map { |option| option["value"] }).to eq(%w[30 50 100])
    expect(controls.at_css("select[name='per_page'] option[selected]")["value"]).to eq("50")
    next_path = admin_classrooms_path(filters.merge(page: 2))
    expect(inventory.at_css(%(nav a[href="#{next_path}"]))).to be_present

    get next_path
    expect(Nokogiri::HTML(response.body).css("#admin_classroom_inventory_table tbody tr").map { |row| row["id"] }).to eq(
      [ "classroom_#{rooms.last.id}" ]
    )

    get admin_classrooms_path, params: filters.merge(sort: "name", per_page: 100)
    inventory = Nokogiri::HTML(response.body)
    expect(inventory.css("#admin_classroom_inventory_table tbody tr").map { |row| row["id"] }).to eq(
      rooms.reverse.map { |room| "classroom_#{room.id}" }
    )
    reset = inventory.at_css("#admin_classroom_inventory_controls a[href='#{admin_classrooms_path}']")
    get reset["href"]
    default_rows = Nokogiri::HTML(response.body).css("#admin_classroom_inventory_table tbody tr").map { |row| row["id"] }
    expect(default_rows.size).to eq(30)
    expect(default_rows.first).to eq("classroom_#{rejected.id}")

    get admin_classrooms_path, params: { status: "unknown", sort: "unknown", per_page: 35 }
    expect(Nokogiri::HTML(response.body).css("#admin_classroom_inventory_table tbody tr").map { |row| row["id"] }).to eq(default_rows)
  end

  it "uses the classroom thumbnail, truncated name and current status in both inventory layouts" do
    classroom = Classroom.create!(teacher:, name: "A classroom with a deliberately long name",
                                  lifecycle_status: :active, approved_at: 1.day.ago)
    suspended = Classroom.create!(teacher:, name: "Suspended classroom", lifecycle_status: :active, approved_at: 1.day.ago,
                                  operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    sign_in admin

    get admin_classrooms_path, params: { status: "active" }
    inventory = Nokogiri::HTML(response.body)
    expect(inventory.at_css("#admin_classroom_inventory_table th").text.strip).to eq("교실")
    identities = inventory.css("#classroom_#{classroom.id} [data-field='classroom-name'], #admin_inventory_card_classroom_#{classroom.id} [data-field='classroom-name']")
    expect(identities.size).to eq(2)
    identities.each do |identity|
      expect(identity.at_css("[data-icon='users-round']")).to be_present
      name = identity.at_css("[title]")
      expect(name.text.strip).to eq(classroom.name.truncate(15))
      expect(name["title"]).to eq(classroom.name)
      expect(identity.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    end
    expect(inventory.at_css("#classroom_#{suspended.id}")).to be_nil

    get admin_classrooms_path, params: { status: "suspended" }
    inventory = Nokogiri::HTML(response.body)
    expect(inventory.at_css("#classroom_#{classroom.id}")).to be_nil
    expect(inventory.at_css("#classroom_#{suspended.id} [data-field='current-status']").text.strip).to eq("운영 정지")
  end

  it "shows the student roster link in both admin list layouts only for allowed classroom states" do
    running = Classroom.create!(teacher:, name: "Running", lifecycle_status: :active, approved_at: 1.day.ago)
    suspended = Classroom.create!(teacher:, name: "Suspended", lifecycle_status: :active, approved_at: 1.day.ago,
                                  operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    closed = Classroom.create!(teacher:, name: "Closed", lifecycle_status: :inactive, approved_at: 1.day.ago,
                               closed_at: Time.current, closure_reason: "Finished")
    pending = apply_classroom
    rejected = Classroom.create!(teacher:, name: "Rejected", lifecycle_status: :rejected)
    cancelled = Classroom.create!(teacher:, name: "Cancelled", lifecycle_status: :cancelled)

    sign_in admin
    get admin_classrooms_path
    expect(response).to have_http_status(:ok)
    inventory = Nokogiri::HTML(response.body)
    [ running, suspended, closed, pending, rejected, cancelled ].each do |room|
      entries = inventory.css("#classroom_#{room.id}, #admin_inventory_card_classroom_#{room.id}")
      expect(entries.size).to eq(2)
      entries.each do |entry|
        actions = entry.at_css("[data-field='actions']")
        expect(actions.at_css("a[href='#{admin_classroom_path(room)}']")).to be_present
        students_link = actions.at_css("a[href='#{classroom_students_path(room)}']")
        activity_link = actions.at_css("a[href='#{content_admin_classroom_path(room)}']")
        name_link = entry.at_css("[data-field='classroom-name'] a[href='#{classroom_path(room)}']")
        if [ running, suspended, closed ].include?(room)
          expect(students_link.text.strip).to eq(I18n.t("classrooms.fields.active_students"))
          expect(activity_link).to be_present
          expect(name_link).to be_present
        else
          expect(students_link).to be_nil
          expect(activity_link).to be_nil
          expect(name_link).to be_nil
        end
      end
    end

    get classroom_students_path(suspended)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(I18n.t("students.actions.new"))
    roster = Nokogiri::HTML(response.body)
    expect(roster.at_css("#admin_classroom_identity [data-field='current-status']").text.strip).to eq("운영 정지")
    expect(roster.at_css("#admin_classroom_identity a[href='#{admin_classroom_path(suspended)}']")).to be_present
    feed_link = roster.at_css("#classroom_student_roster #admin_classroom_identity h1 a[href='#{classroom_path(suspended)}']")
    expect(feed_link.text).to eq(suspended.name)
    expect(feed_link["data-turbo-frame"]).to eq("_top")
    expect(roster.at_css("[data-field='student-tools']")).to be_nil
    get classroom_students_path(pending)
    expect(response).to redirect_to(root_path)
  end

  it "accepts a blank application introduction and limits subsequent changes and display to authorized contexts" do
    sign_in teacher
    get new_classroom_path
    introduction = Nokogiri::HTML(response.body).at_css("textarea[name='classroom[description]']")
    expect(introduction).to be_present
    expect(introduction["required"]).to be_nil
    existing_ids = teacher.taught_classrooms.ids
    expect {
      post classrooms_path, params: { classroom: { name: "No introduction" } }
    }.to change { teacher.taught_classrooms.count }.by(1)
    classroom = teacher.taught_classrooms.where.not(id: existing_ids).sole
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom).to have_attributes(name: "No introduction", description: nil)
    expect(classroom.lifecycle_events.opening_requested.sole.detail).to be_nil

    patch classroom_path(classroom), params: { classroom: {
      description: "Our private introduction", name: "Updated classroom", teacher_id: other.id, brand_color: "red"
    } }
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom.reload).to have_attributes(description: "Our private introduction", name: "Updated classroom", teacher:, brand_color: "stone")
    get classroom_path(classroom)
    expect(response.body).not_to include(classroom.description)

    change_classroom(classroom, :approve)
    get classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("[data-classroom-title-card]").text).to include(classroom.description)
    overlong_description = "a" * 501
    patch classroom_path(classroom), params: { classroom: { description: overlong_description, name: "Draft classroom" } }
    expect(response).to have_http_status(:unprocessable_content)
    form = Nokogiri::HTML(response.body).at_css("#classroom-information-settings form")
    expect(form.at_css("input[name='classroom[name]']")["value"]).to eq("Draft classroom")
    expect(form.at_css("textarea[name='classroom[description]']").text.strip).to eq(overlong_description)
    expect(form.at_css("[role='alert']").text).to include(I18n.t("classrooms.fields.description"))
    expect(classroom.reload).to have_attributes(description: "Our private introduction", name: "Updated classroom")

    patch classroom_path(classroom), params: { classroom: { description: "Draft introduction", name: "" } }
    expect(response).to have_http_status(:unprocessable_content)
    form = Nokogiri::HTML(response.body).at_css("#classroom-information-settings form")
    expect(form.at_css("input[name='classroom[name]']")["value"]).to eq("")
    expect(form.at_css("textarea[name='classroom[description]']").text.strip).to eq("Draft introduction")
    expect(form.at_css("[role='alert']").text).to include(I18n.t("classrooms.fields.name"))
    expect(classroom.reload).to have_attributes(description: "Our private introduction", name: "Updated classroom")
    expect(classroom.lifecycle_events.opening_requested.sole.detail).to be_nil

    other_browser = ActionDispatch::Integration::Session.new(Rails.application)
    other_browser.post user_session_path, params: { user: { email: other.email, password: "password123!" } }
    other_browser.get classroom_path(classroom)
    expect(other_browser.response).to have_http_status(:not_found)
    expect(other_browser.response.body).not_to include(classroom.description)
    other_browser.patch classroom_path(classroom), params: { classroom: { description: "Forbidden", name: "Forbidden" } }
    expect(other_browser.response).to have_http_status(:not_found)
    expect(classroom.reload).to have_attributes(description: "Our private introduction", name: "Updated classroom")
  end

  it "labels request and approval history by the recorded action, including after an approver loses admin status" do
    classroom = apply_classroom
    sign_in teacher
    get edit_classroom_path(classroom)
    pending_history = Nokogiri::HTML(response.body).at_css("#classroom_history")
    expect(pending_history.text).to include("개설 신청", "담당 교사")
    expect(pending_history.text).not_to include("Private application purpose")

    change_classroom(classroom, :approve)
    classroom.update!(description: "Current classroom introduction", brand_color: "teal")
    _student, inactive = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: %w[Reader Former]).call!
    Classrooms::UpdateStudent.new(inactive, actor: teacher).deactivate!

    sign_in admin
    get admin_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[data-back-link][href='#{admin_classrooms_path}']").text.strip).to eq("교실 관리로")
    identity = page.at_css("#admin_classroom_identity")
    expect(identity.at_css("h1").text).to eq(classroom.name)
    expect(identity.at_css("h1 a[href='#{classroom_path(classroom)}']").text).to eq(classroom.name)
    expect(page.css("a[href='#{classroom_path(classroom)}']").size).to eq(1)
    expect(identity.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    expect(identity.at_css("span[aria-hidden='true'][style]")["style"]).to include(classroom.brand_color_hex)
    profile = identity.at_css("a[href='#{user_path(teacher)}']")
    expect(profile.text.strip).to eq(teacher.name)
    expect(identity.at_css("a[href='#{admin_user_path(teacher)}'] img")).to be_present
    expect(identity.at_css('[data-role-badge="lead_teacher"]').text).to eq("담당 교사")
    expect(identity.at_css("[data-field='account-status'], [data-field='teacher-qualification']")).to be_nil
    expect(identity.at_css("[data-active-student-count]").text).to eq(I18n.t("classrooms.active_student_count", count: 1))
    expect(identity.css("[data-field='title-actions'] a").map { |link| [ link.text.strip, link["href"] ] }).to eq(
      [
        [ "학생 관리", classroom_students_path(classroom) ],
        [ "활동", content_admin_classroom_path(classroom) ]
      ]
    )
    expect(identity.text).not_to include("신청 시각", "운영 시작 시각", classroom.description)

    admin_history = page.at_css("#classroom_history")
    expect(admin_history.at_css("h2").text).to eq("운영 이력")
    admin_approval, admin_request = admin_history.css("[data-classroom-event]")
    expect([ admin_approval["data-classroom-event"], admin_request["data-classroom-event"] ]).to eq(%w[opening_approved opening_requested])
    expect(admin_request.at_css("a[href='#{admin_user_path(teacher)}']").text).to eq(teacher.name)
    expect(admin_request.at_css('[data-role-badge="lead_teacher"]').text).to eq("담당 교사")
    expect(admin_request.text).to include("Private application purpose")
    expect(admin_request.at_css("time")["datetime"]).to eq(classroom.lifecycle_events.opening_requested.sole.created_at.iso8601)
    expect(admin_approval.at_css("h3").text).to eq("개설 승인")
    expect(admin_approval.at_css("a[href='#{admin_user_path(admin)}']").text).to eq(admin.name)
    expect(admin_approval.at_css('[data-role-badge="global_admin"]').text).to eq("시스템 관리자")
    expect(classroom.lifecycle_events.opening_approved.sole.actor_id).to eq(admin.id)

    admin.update_column(:global_admin, false)
    sign_in teacher
    patch classroom_path(classroom), params: { classroom: { name: "Renamed classroom", description: "" } }
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom.reload).to have_attributes(name: "Renamed classroom", description: "")
    get edit_classroom_path(classroom)
    history = Nokogiri::HTML(response.body).at_css("#classroom_history")
    expect(history.at_css("h2").text).to eq("운영 이력")
    approval_entry, request_entry = history.css("[data-classroom-event]")
    expect([ approval_entry["data-classroom-event"], request_entry["data-classroom-event"] ]).to eq(%w[opening_approved opening_requested])
    expect(request_entry.at_css("a[href='#{user_path(teacher)}']").text).to eq(teacher.name)
    expect(request_entry.at_css('[data-role-badge="lead_teacher"]').text).to eq("담당 교사")
    expect(request_entry.text).to include("Private application purpose")
    expect(approval_entry.at_css("h3").text).to eq("개설 승인")
    expect(approval_entry.at_css("a[href='#{user_path(admin)}']").text).to eq(admin.name)
    expect(approval_entry.at_css('[data-role-badge="global_admin"]').text).to eq("시스템 관리자")
  end

  it "shows the current operation and retains suspension and restoration reasons newest first" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    suspend_path = new_admin_classroom_operation_suspension_path(classroom)
    restore_path = new_admin_classroom_operation_restoration_path(classroom)

    sign_in admin
    get admin_classroom_path(classroom)
    operations = Nokogiri::HTML(response.body).at_css("#classroom_operation_moderation")
    expect(operations.at_css("[data-field='operation-current-status']").text).to include("운영 중")
    expect(operations.css("a").map { |link| link["href"] }).to eq([ suspend_path ])

    get suspend_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    suspend_action = admin_classroom_operation_suspensions_path(classroom)
    form = page.at_css("form[action='#{suspend_action}']")
    expect(page.at_css("h1").text).to eq("운영 정지")
    expect(page.at_css("a[href='#{user_path(teacher)}']").text).to eq(teacher.name)
    expect(page.css("a[href='#{admin_classroom_path(classroom)}']").map { |link| link.text.strip }).to include("교실 운영 상세로 돌아가기")
    expect(form.at_css("textarea[name='classroom_operation[reason]'][required]")["maxlength"]).to eq(Classroom::REASON_LIMIT.to_s)
    expect(form.at_css("input[type='submit']")["value"]).to eq("운영 정지")
    expect do
      post suspend_action, params: {
        expected_event_id: form.at_css("input[name='expected_event_id']")["value"],
        classroom_operation: { reason: "Scheduled review" }
      }
    end.to change(ClassroomLifecycleEvent, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(flash[:notice]).to eq(I18n.t("classrooms.notices.suspend_operation"))
    expect(classroom.reload).to be_operation_suspended

    get admin_classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    operations = page.at_css("#classroom_operation_moderation")
    expect(operations.at_css("[data-field='operation-current-status']").text).to include("운영 정지")
    expect(operations.at_css("a[href='#{restore_path}']")["class"].split).to include("ui-button-warning")
    expect(operations.text).not_to include(I18n.t("classrooms.restoration_request.title"))
    expect(operations.css("a").map { |link| link["href"] }).to eq(
      [ restore_path, new_admin_classroom_transfer_path(classroom) ]
    )
    expect(operations.text).not_to include("Scheduled review")
    expect(page.at_css("#classroom_history").text).to include("Scheduled review")

    sign_in teacher
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("#classroom_history")).to be_nil

    sign_in admin
    get restore_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("h1").text).to eq("운영 복구")
    expect(page.at_css("[data-classroom-event='operation_suspended']").text).to include("Scheduled review")
    expect(page.css("a[href='#{admin_classroom_path(classroom)}']").map { |link| link.text.strip }).to include("교실 운영 상세로 돌아가기")
    restore_action = admin_classroom_operation_restorations_path(classroom)
    form = page.at_css("form[action='#{restore_action}']")
    expect(form.at_css("input[type='submit']")["value"]).to eq("운영 복구")
    expect do
      post restore_action, params: {
        expected_event_id: form.at_css("input[name='expected_event_id']")["value"],
        classroom_operation: { reason: "Review complete" }
      }
    end.to change(ClassroomLifecycleEvent, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(flash[:notice]).to eq(I18n.t("classrooms.notices.restore_operation"))
    expect(classroom.reload).not_to be_operation_suspended

    get admin_classroom_path(classroom)
    history = Nokogiri::HTML(response.body).at_css("#classroom_history")
    expect(history.css("[data-classroom-event]").map { |event| event["data-classroom-event"] }).to eq(
      %w[operation_restored operation_suspended opening_approved opening_requested]
    )
    expect(history.at_css("[data-classroom-event='operation_restored']").text).to include("사유", "Review complete")
    expect(history.at_css("[data-classroom-event='operation_suspended']").text).to include("Scheduled review")
    { operation_restored: "운영 복구", operation_suspended: "운영 정지" }.each do |event, title|
      entry = history.at_css("[data-classroom-event='#{event}']")
      expect(entry["class"].split).to include("border-amber-200", "bg-amber-50")
      expect(entry.at_css("div.border-l-2")["class"].split).to include("border-amber-300", "bg-white/70")
      expect(entry.at_css("h3").text).to eq(title)
      expect(entry.at_css("[data-role-badge='global_admin']").text).to eq("시스템 관리자")
      expect(entry.at_css("[data-history-actor] a")["href"]).to eq(admin_user_path(admin))
      expect(entry.at_css("time")["datetime"]).to eq(classroom.lifecycle_events.find_by!(event_type: event).created_at.iso8601)
    end
    %w[opening_approved opening_requested].each do |event|
      expect(history.at_css("[data-classroom-event='#{event}']")["class"].split).to include("border-stone-200", "bg-white")
    end

    sign_in teacher
    get edit_classroom_path(classroom)
    teacher_history = Nokogiri::HTML(response.body).at_css("#classroom_history")
    expect(teacher_history.css("[data-classroom-event]").map { |entry| entry["data-classroom-event"] }).to eq(
      %w[operation_restored operation_suspended opening_approved opening_requested]
    )
    history.css("[data-classroom-event]").zip(teacher_history.css("[data-classroom-event]")).each do |admin_entry, teacher_entry|
      expect(admin_entry["class"]).to eq(teacher_entry["class"])
      expect(teacher_entry.text).not_to include("운영 관리")
      expect(admin_entry.text.squish).to eq(teacher_entry.text.squish)
    end
  end

  it "keeps invalid operation reasons on the action form without changing classroom state or history" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    sign_in admin

    suspend_action = admin_classroom_operation_suspensions_path(classroom)
    expect do
      post suspend_action, params: {
        expected_event_id: classroom.lifecycle_events.maximum(:id), classroom_operation: { reason: " " }
      }
    end.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(classroom.reload).not_to be_operation_suspended
    form = Nokogiri::HTML(response.body).at_css("form[action='#{suspend_action}']")
    expect(form.at_css("textarea[aria-invalid='true']")).to be_present
    expect(form.at_css("[role='alert']").text).to include("운영 정지 사유")

    change_classroom(classroom, :suspend_operation, reason: "Scheduled review")
    restore_action = admin_classroom_operation_restorations_path(classroom)
    long_reason = "R" * (Classroom::REASON_LIMIT + 1)
    expect do
      post restore_action, params: {
        expected_event_id: classroom.lifecycle_events.maximum(:id), classroom_operation: { reason: long_reason }
      }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.media_type).to eq("text/html")
    expect(classroom.reload).to be_operation_suspended
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-classroom-event='operation_suspended']").text).to include("Scheduled review")
    form = page.at_css("form[action='#{restore_action}']")
    reason_input = form.at_css("textarea[aria-invalid='true']")
    expect(reason_input.text.strip).to eq(long_reason)
    expect(reason_input["aria-describedby"].split).to include(form.at_css("[role='alert']")["id"])
  end

  it "keeps suspension separate from the application route and rejects stale submissions" do    classroom = apply_classroom
    change_classroom(classroom, :approve)
    sign_in admin

    expect do
      submit_operation(admin_classroom_operations_path(classroom), classroom, :suspend_operation, reason: "Legacy use")
    end.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to redirect_to(root_path)

    suspend_path = new_admin_classroom_operation_suspension_path(classroom)
    suspend_action = admin_classroom_operation_suspensions_path(classroom)
    get suspend_path
    stale_event_id = Nokogiri::HTML(response.body).at_css("input[name='expected_event_id']")["value"]
    change_classroom(classroom, :suspend_operation, reason: "Another review")
    change_classroom(classroom, :restore_operation, reason: "Completed")

    expect do
      post suspend_action, params: { expected_event_id: stale_event_id, classroom_operation: { reason: "Stale review" } }
    end.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(flash[:alert]).to eq(I18n.t("classrooms.alerts.stale_action"))
    expect(classroom.reload).not_to be_operation_suspended
  end

  it "rejects classroom operation suspension requests from teachers" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    suspend_path = new_admin_classroom_operation_suspension_path(classroom)
    suspend_action = admin_classroom_operation_suspensions_path(classroom)
    sign_in teacher
    get suspend_path
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    expect do
      post suspend_action, params: {
        expected_event_id: classroom.lifecycle_events.maximum(:id), classroom_operation: { reason: "Teacher review" }
      }
    end.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to have_http_status(:not_found)
    expect(classroom.reload).not_to be_operation_suspended
  end

  it "shows all active student avatars in attendance order with profile tooltips in the title card" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    students = Classroom::MAX_ACTIVE_STUDENTS.downto(1).map do |number|
      classroom.students.create!(name: "Private reader #{number}", student_number: number,
        avatar_key: Student::AVATAR_KEYS.first)
    end
    inactive = classroom.students.create!(name: "Inactive reader", student_number: 1,
      avatar_key: Student::AVATAR_KEYS.last, active: false)
    sign_in teacher
    get classroom_path(classroom)

    expect(response).to have_http_status(:ok)
    card = Nokogiri::HTML(response.body).at_css("[data-classroom-title-card]")
    expect(card.at_css("h1").text).to eq(classroom.name)
    teacher_link = card.at_css("a[href='#{classroom_teacher_profile_path(classroom)}']")
    expect(teacher_link.text).to include(I18n.t("classrooms.teacher_name", name: teacher.name))
    expect(teacher_link.at_css("img")).to be_present
    expect(card.at_css("[data-active-student-count]").text)
      .to eq(I18n.t("classrooms.active_student_count", count: Classroom::MAX_ACTIVE_STUDENTS))
    avatars = card.css("[data-classroom-student-avatars] a")
    expect(avatars.map { |link| link["href"] })
      .to eq(students.reverse.map { |student| classroom_student_profile_path(classroom, student) })
    expect(avatars.size).to eq(40)
    expect(avatars.first["aria-label"]).to eq(I18n.t("classrooms.student_profile_label", number: 1, name: students.last.name))
    expect(avatars).to all(have_attributes(text: a_string_matching(/\A\s*\z/)))
    expect(card.css("[data-classroom-student-avatars] a > img[alt='']").size).to eq(40)
    expect(avatars.map { |link| link["title"] }).to eq(students.reverse.map(&:name))
    expect(card.to_html).not_to include(inactive.name, classroom_student_profile_path(classroom, inactive))
    expect(card.at_css("a[href='#{edit_classroom_path(classroom)}']")).to be_present
    expect(card.at_css("a[href='#{classroom_students_path(classroom)}']")).to be_nil
    expect(card.text).to include(classroom.description)
    expect(Nokogiri::HTML(response.body).at_css("#classroom_history")).to be_nil
  end

  it "separates student management, the content placeholder and classroom settings for the current teacher" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    sign_in teacher
    settings_path = edit_classroom_path(classroom)
    student_path = classroom_students_path(classroom)
    content_path = content_classroom_path(classroom)
    [ settings_path, student_path, content_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      nav = page.at_css("nav[aria-label='#{I18n.t('classrooms.actions.manage')}']")
      expect(nav.css("a").map { |link| link["href"] }).to eq([ student_path, content_path, settings_path ])
      expect(nav.css("a[aria-current='page']").map { |link| link["href"] }).to eq([ path ])
      expect(page.at_css("a[data-back-link][href='#{classroom_path(classroom)}']")).to be_present
      case path
      when settings_path
        information = page.at_css("#classroom-information-settings")
        expect(information.at_css("h2").text).to eq("교실 정보")
        form = information.at_css("form[action='#{classroom_path(classroom)}']")
        expect(form.at_css("input[name='classroom[name]'][required]")["value"]).to eq(classroom.name)
        introduction = form.at_css("textarea[name='classroom[description]'][rows='5']")
        expect(introduction.text.strip).to eq("Private application purpose")
        expect(introduction["required"]).to be_nil
        expect(form.at_css("a[href='#{classroom_path(classroom)}']").text).to eq("취소")
        expect(page.text).not_to include("신청 시각", "운영 시작 시각")
        expect(page.at_css("#classroom_history")).to be_present
        close_link = page.at_css("a[href='#{new_classroom_operation_path(classroom, operation: :close)}']")
        expect(close_link.text).to eq("교실 운영 종료")
        expect(close_link.ancestors("section").first.at_css("h2").text).to eq(close_link.text)
      when student_path
        expect(page.at_css("a[href='#{new_classroom_student_path(classroom, status: 'active')}']")).to be_present
        expect(page.at_css("form[action='#{login_info_classroom_student_credentials_path(classroom)}']")).to be_present
      when content_path
        expect(page.at_css("form[action='#{content_path}'] input[name='content_q']")).to be_present
        expect(page.at_css("#classroom_content_timeline").text).to include(I18n.t("content_inventory.empty"))
        expect(response.body).not_to include("Private application purpose")
      end
    end
  end

  it "confirms classroom closure on entry and final submission while preserving teacher read access" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    sign_in teacher
    close_path = new_classroom_operation_path(classroom, operation: :close)

    get edit_classroom_path(classroom)
    close_link = Nokogiri::HTML(response.body).at_css("a[href='#{close_path}']")
    expect(close_link["data-confirm-navigation-message-value"]).to eq(I18n.t("classrooms.confirmations.close"))
    expect {
      get close_path
    }.not_to change { classroom.reload.lifecycle_status }
    form = Nokogiri::HTML(response.body).at_css("form[action='#{classroom_operations_path(classroom)}']")
    expect(form["data-turbo-confirm"]).to eq(I18n.t("classrooms.confirmations.close"))

    submit_operation(classroom_operations_path(classroom), classroom, :close, reason: "Finished")
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom.reload).to be_inactive
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("classroom_feed.read_only"))
  end

  it "lets a student open avatar profiles and requires a User session for every management destination" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    student = classroom.students.create!(name: "Private reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first,
      student_pin: "0074")
    post public_student_login_path(student_login_token: classroom.student_login_token),
      params: { student_id: student.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(classroom))
    get classroom_path(classroom)
    card = Nokogiri::HTML(response.body).at_css("[data-classroom-title-card]")
    identity = card.at_css("[data-classroom-title-identity]")
    expect(identity.at_css("h1").text).to eq(classroom.name)
    expect(identity.text).to include(I18n.t("classrooms.teacher_name", name: teacher.name), I18n.t("classrooms.statuses.active"))
    description = card.at_css("[data-classroom-title-description]")
    expect(description.text).to eq(classroom.description)
    expect(description.parent).to eq(identity.parent)
    expect(card.at_css("[data-classroom-title-actions]")).to be_nil
    expect(card.at_css("form[action='#{login_info_classroom_student_credentials_path(classroom)}']")).to be_nil
    link = card.at_css("[data-classroom-student-avatars] a")
    expect(link["href"]).to eq(classroom_student_profile_path(classroom, student))
    expect(link["title"]).to eq(student.name)
    expect(link["aria-label"]).to include(student.name)
    expect(card.text).to include(classroom.description)
    get link["href"]
    expect(response).to have_http_status(:ok)

    destinations = [ edit_classroom_path(classroom), classroom_students_path(classroom),
      content_classroom_path(classroom) ]
    get classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).css("[data-classroom-title-card] a").map { |item| item["href"] } & destinations).to be_empty
    destinations.each do |path|
      get path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  it "keeps read-only closed settings available to the current qualified teacher" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    change_classroom(classroom, :close, actor: teacher, reason: "Finished")
    sign_in teacher
    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-classroom-title-card] a[href='#{edit_classroom_path(classroom)}']")).to be_present
    expect(page.at_css("#classroom_history")).to be_nil

    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#classroom_history").text).to include("Finished")
    expect(page.at_css("#classroom-information-settings").text).to include(classroom.description)
    expect(page.at_css("#classroom-information-settings form")).to be_nil
    expect(page.at_css("a[href='#{classroom_students_path(classroom)}']")).to be_present
    expect(page.at_css("a[href='#{content_classroom_path(classroom)}']")).to be_nil
    expect(page.at_css("a[href^='#{new_classroom_operation_path(classroom)}']")).to be_nil
    patch classroom_path(classroom), params: { classroom: { description: "Forbidden update", name: "Forbidden update" } }
    expect(response).to redirect_to(root_path)
    expect(classroom.reload).to have_attributes(description: "Private application purpose", name: "Reading classroom")
    get content_classroom_path(classroom)
    expect(response).to redirect_to(root_path)

    member = User.create!(name: "Member", email: "classroom-request-member@example.com", password: "password123!")
    [ other, member, admin ].each do |actor|
      browser = open_session
      browser.post user_session_path, params: { user: { email: actor.email, password: "password123!" } }
      expect(browser.response).to redirect_to(root_path)
      [ edit_classroom_path(classroom), content_classroom_path(classroom) ].each do |path|
        browser.get path
        expect(browser.response).to have_http_status(:not_found),
          "actor=#{actor.email}, path=#{path}, status=#{browser.response.status}"
      end
    end
  end

  it "rejects application by an ordinary member and hides creation when the teacher reaches the limit" do
    teacher.update!(teacher: false)
    sign_in teacher
    get new_classroom_path
    expect(response).to redirect_to(root_path)
    expect {
      post classrooms_path, params: { classroom: { name: "Blocked", description: "Read" } }
    }.not_to change(Classroom, :count)
    expect(response).to redirect_to(root_path)

    teacher.reload
    teacher.update!(teacher: true)
    3.times { apply_classroom }
    get classrooms_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{new_classroom_path}']")).to be_nil
    expect(page.css("#classroom-list article").size).to eq(3)
    expect {
      post classrooms_path, params: { classroom: { name: "Over limit", description: "Read" } }
    }.not_to change(Classroom, :count)
  end

  it "limits a suspended classroom to basic information and permits a deregistered teacher to close it" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke,
                                           reason: "Private registration memo", expected_change_id: nil).call!
    sign_in teacher
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("담당 교사 등록 해제", classroom.name)
    expect(response.body).not_to include("Private application purpose", "Private registration memo")
    expect(Nokogiri::HTML(response.body).at_css("#classroom_history")).to be_nil
    expect(Nokogiri::HTML(response.body).at_css("[data-classroom-student-avatars], [data-active-student-count]")).to be_nil

    get edit_classroom_path(classroom)
    expect(response.body).to include("운영 종료")
    nav = Nokogiri::HTML(response.body).at_css("nav[aria-label='#{I18n.t('classrooms.actions.manage')}']")
    expect(nav.css("a").map { |link| link["href"] }).to eq([ edit_classroom_path(classroom) ])
    patch classroom_path(classroom), params: { classroom: { name: "Forbidden update", description: "Forbidden update" } }
    expect(response).to redirect_to(root_path)
    expect(classroom.reload).to have_attributes(name: "Reading classroom", description: "Private application purpose")
    get content_classroom_path(classroom)
    expect(response).to redirect_to(root_path)
    get new_classroom_operation_path(classroom, operation: :close)
    expect(response).to have_http_status(:ok)
    submit_operation(classroom_operations_path(classroom), classroom, :close, reason: "Finished")
    expect(response).to redirect_to(classrooms_path)
    expect(classroom.reload).to be_inactive
    get classroom_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in admin
    get admin_classroom_path(classroom)
    expect(response.body).to include("Finished", "Private application purpose")
    detail = Nokogiri::HTML(response.body)
    expect(detail.at_css("#classroom_operation_moderation").text).to include("종료 시각", I18n.l(classroom.closed_at, format: :short))
    history = detail.at_css("#classroom_history")
    closure = history.at_css("[data-classroom-event='operations_closed']")
    expect(closure.at_css("h3").text).to eq("운영 종료")
    expect(closure["class"].split).to include("bg-white", "border-stone-200")
    expect(closure.text).to include("Finished")
    suspension = history.at_css("[data-classroom-event='operation_suspended']")
    expect(suspension.at_css("h3").text).to eq("운영 정지")
    expect(suspension["class"].split).to include("bg-amber-50", "border-amber-200")
    expect(suspension.at_css("[data-history-actor] a")["href"]).to eq(admin_user_path(admin))
    expect(suspension.at_css("[data-role-badge]")).to be_nil
    expect(suspension.text.squish).to include("발생 원인 담당 교사 등록 해제")
    expect(history.text).not_to include("Private registration memo")
    expect(detail.at_css("#classroom_operation_moderation").css("a")).to be_empty
    expect {
      submit_operation(admin_classroom_operations_path(classroom), classroom, :approve)
    }.not_to change(ClassroomLifecycleEvent, :count)
    expect(classroom.reload).to be_inactive
  end

  it "blocks approval of a pending classroom whose teacher was suspended after the approval page was opened" do
    classroom = apply_classroom
    sign_in admin
    get new_admin_classroom_operation_path(classroom, operation: :approve)
    expect(response).to have_http_status(:ok)
    Users::SuspendAccount.new(teacher, actor: admin, public_reason: "other").call!
    expect {
      submit_operation(admin_classroom_operations_path(classroom), classroom, :approve)
    }.not_to change(ClassroomLifecycleEvent, :count)
    expect(classroom.reload).to be_pending_approval
    get admin_classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{new_admin_classroom_operation_path(classroom, operation: :approve)}']")).to be_nil
    expect(page.at_css("a[href='#{new_admin_classroom_operation_path(classroom, operation: :reject)}']")).to be_present
  end

  it "requires a rejection reason in Turbo submissions and keeps rejected and cancelled applications read-only" do
    rejected = apply_classroom
    cancelled = apply_classroom
    sign_in admin
    get new_admin_classroom_operation_path(rejected, operation: :reject)
    expect(response).to have_http_status(:ok)
    expect {
      post admin_classroom_operations_path(rejected), params: {
        operation: "reject", expected_event_id: rejected.lifecycle_events.maximum(:id),
        classroom_operation: { reason: " " }
      }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change(ClassroomLifecycleEvent, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(rejected.reload).to be_pending_approval

    submit_operation(admin_classroom_operations_path(rejected), rejected, :reject, reason: "Review purpose")
    expect(rejected.reload).to be_rejected
    sign_in teacher
    get classroom_path(rejected)
    expect(response.body).to include("Review purpose")
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{edit_classroom_path(rejected)}']")).to be_nil

    get new_classroom_operation_path(cancelled, operation: :cancel)
    expect(response).to have_http_status(:ok)
    submit_operation(classroom_operations_path(cancelled), cancelled, :cancel)
    expect(response).to redirect_to(classroom_path(cancelled))
    expect(cancelled.reload).to be_cancelled
    expect(cancelled.lifecycle_events.opening_cancelled.sole.detail).to be_nil
  end

  it "shows an active classroom withdrawal error and preserves the account" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    sign_in teacher
    delete account_withdrawal_path, params: { account_withdrawal: { current_password: "password123!" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("운영 중인 담당 교실을 먼저 종료해 주세요.", classroom.name)
    expect(teacher.reload).not_to be_withdrawn
    expect(classroom.reload).to be_active
  end

  it "shows the recorded teacher on application, cancellation, and direct closure notices" do
    teacher.update!(name: "해웃 <i data-injected>")
    classroom = apply_classroom(name: "함께 읽는 <i data-injected> 교실")
    cancelled = apply_classroom(name: "열린 교실")
    change_classroom(classroom, :approve)
    change_classroom(classroom, :close, actor: teacher, reason: "Term complete")
    change_classroom(cancelled, :cancel, actor: teacher)
    deliver_classroom_notices(admin, classroom.lifecycle_events.opening_requested.sole,
                             classroom.lifecycle_events.operations_closed.sole, cancelled.lifecycle_events.opening_cancelled.sole)
    classroom.update_column(:teacher_id, other.id)
    teacher.update_column(:teacher, false)
    sign_in admin

    get notifications_path

    cards = Nokogiri::HTML(response.body).css("article")
    expected = {
      "#{teacher.name}님이 #{classroom.name} 개설을 신청했습니다." => [ classroom, nil ],
      "#{teacher.name}님이 #{cancelled.name} 개설 신청을 취소했습니다." => [ cancelled, nil ],
      "#{teacher.name}님이 #{classroom.name}의 운영을 종료했습니다." => [ classroom, "Term complete" ]
    }
    expected.each do |message, (record, reason)|
      card = cards.find { |article| notification_text(article.at_css("a > p")) == message }
      expect(card).to be_present
      actor_identity, classroom_identity = card.css("[data-notification-identity]")
      expect([ actor_identity, classroom_identity ].map { |node| notification_text(node) }).to eq([ teacher.name, record.name ])
      expect(actor_identity.at_css(".inline-block.align-middle > img.size-6")["src"]).to include(format("user_profile_%02d_128", teacher.default_avatar_index))
      expect(classroom_identity.at_css(".inline-block.align-middle > .size-6 [data-icon='users-round']")).to be_present
      expect(card.css("a").map { |link| link["href"] }).to eq([ admin_classroom_path(record) ])
      reason_box = card.at_css("[data-notification-public-reason] p:last-child")
      expect(reason_box&.text).to eq(reason)
    end
    expect(cards.css("[data-injected]")).to be_empty
    expect(cards.text).not_to include(other.name, classroom.description)

    admin.update_column(:global_admin, false)
    get notifications_path
    cards = Nokogiri::HTML(response.body).css("article")
    expect(cards.size).to be >= expected.size
    expect(cards.map { |card| notification_text(card.at_css("a > p")) }).to all(eq(I18n.t("classrooms.notifications.unavailable")))
    expect(cards.css("[data-notification-identity], [data-notification-public-reason]")).to be_empty
    expect(cards.text).not_to include(classroom.name, teacher.name, "Term complete")
  end

  it "uses the system logo and shows only event reasons for direct administrator decisions" do
    classroom = apply_classroom(name: "독서 교실")
    rejected = apply_classroom(name: "신청 교실")
    rejection_reason = "Please review <i data-injected>"
    change_classroom(classroom, :approve)
    change_classroom(rejected, :reject, reason: rejection_reason)
    change_classroom(classroom, :suspend_operation, reason: "Public suspension reason")
    change_classroom(classroom, :restore_operation, reason: "Public restoration reason")
    deliver_classroom_notices(teacher, *classroom.lifecycle_events.where(actor: admin), rejected.lifecycle_events.opening_rejected.sole)
    admin.update_column(:global_admin, false)
    sign_in teacher

    get notifications_path

    cards = Nokogiri::HTML(response.body).css("article")
    expected = {
      "시스템 관리자가 #{classroom.name} 개설을 승인했습니다." => [ classroom, nil ],
      "시스템 관리자가 #{rejected.name} 개설 신청을 거절했습니다." => [ rejected, rejection_reason ],
      "시스템 관리자가 #{classroom.name}의 운영을 정지했습니다." => [ classroom, "Public suspension reason" ],
      "시스템 관리자가 #{classroom.name}의 운영을 복구했습니다." => [ classroom, "Public restoration reason" ]
    }
    expect(cards.map { |card| notification_text(card.at_css("a > p")) }).to match_array(expected.keys)
    cards.each do |card|
      record, reason = expected.fetch(notification_text(card.at_css("a > p")))
      expect(card.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ "시스템 관리자", record.name ])
      expect(card.at_css("img.size-6[src*='system_admin_128']")).to be_present
      expect(card.at_css(".size-6 [data-icon='users-round']")).to be_present
      expect(card.css("a").map { |link| link["href"] }).to eq([ classroom_path(record) ])
      expect(card.at_css("[data-notification-public-reason] p:last-child")&.text).to eq(reason)
    end
    expect(cards.css("[data-injected]")).to be_empty
    expect(cards.text).not_to include(admin.name, teacher.name, classroom.description)
  end

  %w[teacher_registration_revoked account_suspended].each do |cause|
    it "shows a neutral suspension notice with the public #{cause} label" do
      classroom = apply_classroom
      change_classroom(classroom, :approve)
      if cause == "teacher_registration_revoked"
        Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke,
                                               reason: "Private registration memo", expected_change_id: nil).call!
      else
        Users::SuspendAccount.new(teacher, actor: admin, public_reason: "other", internal_note: "Private account memo").call!
        Users::RestoreAccount.new(teacher, actor: admin, public_reason: "Restored account",
                                 expected_action_id: teacher.current_suspension_action.id).call!
      end
      deliver_classroom_notices(teacher, classroom.lifecycle_events.operation_suspended.sole)
      sign_in teacher

      get notifications_path

      cards = Nokogiri::HTML(response.body).css("article")
      card = cards.find { |article| notification_text(article.at_css("a > p")) == "#{classroom.name}의 운영이 정지되었습니다." }
      expect(card).to be_present
      expect(card.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ classroom.name ])
      expect(card.at_css("img")).to be_nil
      expect(card.at_css("[data-notification-public-reason] p:last-child").text).to eq(I18n.t("classrooms.causes.#{cause}"))
      expect(card.text).not_to include(admin.name, cause)
      expect(cards.text).not_to include("Private registration memo", "Private account memo")
    end
  end

  it "keeps the applicant withdrawal cause and falls back for the withdrawn actor's earlier application" do
    classroom = apply_classroom
    opening = classroom.lifecycle_events.opening_requested.sole
    Users::WithdrawAccount.new(teacher, current_password: "password123!").call!
    deliver_classroom_notices(admin, opening, classroom.lifecycle_events.opening_cancelled.sole)
    sign_in admin

    get notifications_path

    cards = Nokogiri::HTML(response.body).css("article")
    expect(cards.map { |card| notification_text(card.at_css("a > p")) }).to contain_exactly(
      "#{classroom.name} 개설 신청이 접수되었습니다.", "#{classroom.name} 개설 신청이 취소되었습니다."
    )
    expect(cards.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ classroom.name ] * 2)
    expect(cards.css("img")).to be_empty
    expect(cards.css("[data-notification-public-reason] p:last-child").map(&:text)).to eq([ I18n.t("classrooms.causes.account_withdrawn") ])
    expect(cards.text).not_to include(User::WITHDRAWN_NAME, classroom.description)
  end

  it "displays a system closure notification and routes it through the current classroom read policy" do
    classroom = apply_classroom(name: "정기 종료 교실")
    change_classroom(classroom, :approve)
    classroom.close_operation!(actor: nil, reason: "annual_closure", cause: "annual_closure")
    event = classroom.lifecycle_events.automatically_closed.sole
    Notification.find_or_create_by!(recipient: teacher, actor: nil, action: :classroom_automatically_closed, notifiable: event)

    { admin => admin_classroom_path(classroom), teacher => edit_classroom_path(classroom) }.each do |viewer, path|
      sign_in viewer
      get path
      entry = Nokogiri::HTML(response.body).at_css("#classroom_history [data-classroom-event='automatically_closed']")
      expect(entry.at_css("h3").text).to eq("운영 종료")
      expect(entry["class"].split).to include("bg-white", "border-stone-200")
      expect(entry.at_css("[data-history-actor]").text).to eq("시스템")
      expect(entry.at_css("[data-role-badge]")).to be_nil
      expect(entry.at_css("time")["datetime"]).to eq(event.created_at.iso8601)
      expect(entry.text.squish).to include("발생 원인 정기 교실 운영 종료")
    end

    sign_in teacher
    get notifications_path
    page = Nokogiri::HTML(response.body)
    card = page.css("article").find { |article| article.at_css("[data-notification-public-reason]") }
    expect(card.at_css("a")["href"]).to eq(classroom_path(classroom))
    expect(notification_text(card.at_css("a > p"))).to eq("#{classroom.name}의 운영이 자동 종료되었습니다.")
    expect(card.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ classroom.name ])
    expect(card.at_css(".size-6 [data-icon='users-round']")).to be_present
    expect(card.at_css("img")).to be_nil
    expect(card.at_css("[data-notification-public-reason] p:last-child").text).to eq(I18n.t("classrooms.causes.annual_closure"))

    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke, expected_change_id: nil).call!
    get notifications_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{classroom_path(classroom)}']")).to be_nil
    expect(page.css("article a[href='#{classrooms_path}']").map { |link| notification_text(link) }).to include(
      a_string_including("#{classroom.name}의 운영이 자동 종료되었습니다.", I18n.t("classrooms.causes.annual_closure"))
    )
  end
end
