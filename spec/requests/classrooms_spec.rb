require "rails_helper"

RSpec.describe "Classroom operations", type: :request do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-request-teacher@example.com", password: "password123!", teacher: true) }
  let(:other) { User.create!(name: "Other teacher", email: "classroom-request-other@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-request-admin@example.com", password: "password123!", global_admin: true) }

  def apply_classroom
    Classrooms::Apply.new(Classroom.new(name: "Reading classroom", application_purpose: "Private application purpose"), actor: teacher).call!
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

  it "shows application, approval and management through the normal teacher and administrator routes" do
    sign_in teacher
    get classrooms_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("main h1").text).to eq("독서 교실")
    expect(page.at_css("main h1").ancestors("section").first.at_css("a[href='#{new_classroom_path}']")).to be_present
    expect(page.at_css("#classroom-list h2").text).to eq("교실 목록")
    expect(page.at_css("#classroom-list").text).to include(I18n.t("classrooms.empty"))
    expect(page.at_css("#classroom-news h2").text).to eq("교실 소식")
    expect(page.at_css("#classroom-news").text).to include(I18n.t("classrooms.index.empty_news"))
    get new_classroom_path
    expect(response).to have_http_status(:ok)

    expect {
      post classrooms_path, params: { classroom: {
        name: "Reading classroom", description: "Introduction", application_purpose: "Read together",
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

    get manage_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("신청 취소")
    sign_in other
    get classroom_path(classroom)
    expect(response).to have_http_status(:not_found)
    get admin_classrooms_path
    expect(response).to redirect_to(root_path)

    sign_in admin
    get admin_classroom_path(classroom)
    expect(response.body).to include("Read together", "개설 승인", "개설 거절")
    get new_admin_classroom_operation_path(classroom, operation: :approve)
    expect(response).to have_http_status(:ok)
    expect {
      submit_operation(admin_classroom_operations_path(classroom), classroom, :approve)
    }.to change(ClassroomLifecycleEvent, :count).by(1)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.reload).to be_active
    expect(classroom.approved_at).to be_present
  end

  it "rejects application by an ordinary member and hides creation when the teacher reaches the limit" do
    teacher.update!(teacher: false)
    sign_in teacher
    get new_classroom_path
    expect(response).to redirect_to(root_path)
    expect {
      post classrooms_path, params: { classroom: { name: "Blocked", application_purpose: "Read" } }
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
      post classrooms_path, params: { classroom: { name: "Over limit", application_purpose: "Read" } }
    }.not_to change(Classroom, :count)
  end

  it "limits a suspended classroom to basic information and permits a deregistered teacher to close it" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke, expected_change_id: nil).call!
    sign_in teacher
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("담당 교사 등록 해제", classroom.name)
    expect(response.body).not_to include("Private application purpose")
    expect(Nokogiri::HTML(response.body).at_css("#classroom_history")).to be_nil

    get manage_classroom_path(classroom)
    expect(response.body).to include("운영 종료")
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
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{manage_classroom_path(rejected)}']")).to be_nil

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

  it "displays a system closure notification and routes it through the current classroom read policy" do
    classroom = apply_classroom
    change_classroom(classroom, :approve)
    classroom.close_operation!(actor: nil, reason: "annual_closure", cause: "annual_closure")
    event = classroom.lifecycle_events.automatically_closed.sole
    Notification.find_or_create_by!(recipient: teacher, actor: nil, action: :classroom_automatically_closed, notifiable: event)

    sign_in teacher
    get notifications_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{classroom_path(classroom)}']").text).to include("교실 운영이 정기 종료되었습니다.")

    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke, expected_change_id: nil).call!
    get notifications_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{classroom_path(classroom)}']")).to be_nil
    expect(page.css("a[href='#{classrooms_path}']").map(&:text)).to include(a_string_including("교실 운영이 정기 종료되었습니다."))
  end
end
