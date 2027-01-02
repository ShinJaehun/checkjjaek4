require "rails_helper"

RSpec.describe "Classroom transfer request management", type: :request do
  let(:teacher) { create_user("Current", teacher: true) }
  let(:target) { create_user("Receiving", teacher: true) }
  let(:outsider) { create_user("Other", teacher: true) }
  let(:admin) { create_user("Operator", global_admin: true) }
  let(:classroom) { create_classroom(teacher) }

  def create_user(name, **attributes)
    User.create!(name:, email: "transfer-management-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher)
    Classroom.create!(teacher:, name: "Reading Circle", description: "Books we read together",
                      lifecycle_status: :active, approved_at: Time.current)
  end

  def request_transfer(actor: teacher, restore_on_acceptance: false)
    Classrooms::RequestTransfer.new(classroom, actor:, target_teacher: target, expected_teacher_id: teacher.id,
      expected_teacher_assignment_version: 1, expected_suspension_event_id: classroom.current_suspension_event&.id,
      restore_on_acceptance:).call!
  end

  def page
    Nokogiri::HTML(response.body)
  end

  it "shows incoming requests in the classroom list and leaves outgoing requests in settings" do
    transfer = request_transfer
    sign_in target
    get classrooms_path
    expect(response).to have_http_status(:ok)
    expect(page.at_css("#mobile-navigation-links a[href='#{classrooms_path}']")).to be_present
    expect(page.at_css("a[href='#{new_classroom_path}']")).to be_present
    incoming = page.at_css("#received-classroom-transfers")
    expect(incoming.at_css("h2").text).to eq("교실 인계 요청")
    expect(incoming.at_css("a[href='/classroom_transfer_requests/#{transfer.id}']")).to be_nil
    expect(incoming.css("form").map { |form| form["action"] }).to eq(
      [ reject_classroom_transfer_request_path(transfer), accept_classroom_transfer_request_path(transfer) ]
    )
    expect(incoming.text).not_to include(
      I18n.t("classrooms.transfer_requests.operation_after_acceptance.keep_title"),
      I18n.t("classrooms.transfer.restore_on_acceptance")
    )
    expect(page.at_css("#sent-classroom-transfers")).to be_nil

    sign_in teacher
    get classrooms_path
    expect(page.css("#received-classroom-transfers, #sent-classroom-transfers")).to be_empty
    get edit_classroom_path(classroom)
    outgoing = page.at_css("#classroom-transfer-settings")
    expect(outgoing.at_css("[data-transfer-status='pending']")).to be_present
    expect(outgoing.at_css("form[action='#{cancel_classroom_transfer_request_path(transfer)}']")["data-turbo-confirm"])
      .to eq(I18n.t("classrooms.transfer_requests.confirm_cancel"))
    expect(outgoing.at_css("a[href='/classroom_transfer_requests/#{transfer.id}']")).to be_nil

    sign_in outsider
    get classrooms_path
    expect(page.css("#received-classroom-transfers, #sent-classroom-transfers")).to be_empty
  end

  it "keeps the rejected request in the database and removes it from the classroom list" do
    transfer = request_transfer
    sign_in target
    patch reject_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(classrooms_path)
    expect(transfer.reload).to be_rejected

    [ target, teacher ].each do |participant|
      sign_in participant
      get classrooms_path
      expect(page.css("#received-classroom-transfers, #sent-classroom-transfers")).to be_empty
    end
  end

  it "exposes the permitted classroom summary before acceptance without granting classroom access" do
    student = classroom.students.create!(name: "Restricted student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    book = Book.create!(title: "Reading activity")
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private discussion")
    transfer = request_transfer
    sign_in target

    get classrooms_path
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    request_card = page.at_css("#received-classroom-transfers li")
    expect(request_card.at_css("svg[data-icon='users-round']")).to be_present
    expect(request_card.text).to include(classroom.name, classroom.description, teacher.name, I18n.t("classrooms.statuses.active"))
    expect(request_card.css("dl dt").map(&:text)).to eq(%w[requester opened_on requested_at registered_students].map { |key| I18n.t("classrooms.transfer_requests.#{key}") })
    expect(request_card.css("dl dd").map(&:text)).to eq([
      teacher.name, I18n.l(classroom.approved_at.to_date, format: :book_note), I18n.l(transfer.created_at, format: :long),
      I18n.t("classrooms.transfer_requests.registered_student_count", count: 1)
    ])
    expect(request_card.at_css("a[href='#{user_path(teacher)}']")).to be_present
    expect(request_card.at_css("form[action='#{accept_classroom_transfer_request_path(transfer)}']")["data-turbo-confirm"])
      .to eq(I18n.t("classrooms.transfer_requests.confirm_accept"))
    expect(request_card.at_css("form[action='#{reject_classroom_transfer_request_path(transfer)}']")["data-turbo-confirm"])
      .to eq(I18n.t("classrooms.transfer_requests.confirm_reject"))
    expect(request_card.text).not_to include(student.name, private_post.content)
    expect(request_card.at_css("a[href='#{classroom_path(classroom)}']")).to be_nil

    [ classroom_path(classroom), classroom_students_path(classroom), classroom_student_profile_path(classroom, student),
      classroom_student_library_path(classroom, student), classroom_book_path(classroom, book),
      classroom_jjaek_path(classroom, private_post) ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it "removes the request detail route for all users and limits processing by role" do
    transfer = request_transfer
    [ teacher, target, outsider ].each do |user|
      sign_in user
      get "/classroom_transfer_requests/#{transfer.id}"
      expect(response).to have_http_status(:not_found)
    end

    [ outsider, admin ].each do |user|
      sign_in user
      [ accept_classroom_transfer_request_path(transfer), reject_classroom_transfer_request_path(transfer),
        cancel_classroom_transfer_request_path(transfer) ].each do |path|
        sign_in user
        patch path
        expect(response).to have_http_status(:not_found)
      end
    end

    sign_in teacher
    patch accept_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:forbidden)
    patch reject_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:forbidden)
    sign_in target
    patch cancel_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:forbidden)
    expect(transfer.reload).to be_pending
  end

  it "accepts once, removes the request card, and returns stale actions to an accessible list" do
    transfer = request_transfer
    sign_in target
    expect { patch accept_classroom_transfer_request_path(transfer) }.to change(Notification, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(classroom_path(classroom))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(transfer.reload).to have_attributes(status: "accepted", processed_by: target)
    expect(classroom.reload).to have_attributes(teacher: target, teacher_assignment_version: 2)
    accepted_event = classroom.lifecycle_events.teacher_transferred.sole
    expect(accepted_event.actor).to eq(teacher)
    expect(Notification.where(notifiable: accepted_event).sole).to have_attributes(
      action: "classroom_transfer_completed", recipient: teacher, actor: target
    )
    get classrooms_path
    expect(page.at_css("#received-classroom-transfers")).to be_nil

    sign_in teacher
    get classroom_path(classroom)
    expect(response).to have_http_status(:not_found)
    patch cancel_classroom_transfer_request_path(transfer)
    expect(response).to redirect_to(classrooms_path)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer_requests.processed"))

    sign_in target
    expect { patch accept_classroom_transfer_request_path(transfer) }.not_to change { classroom.lifecycle_events.teacher_transferred.count }
    expect(response).to redirect_to(classrooms_path)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer_requests.processed"))
    expect(classroom.reload.teacher_assignment_version).to eq(2)
    expect(Notification.where(notifiable: accepted_event).count).to eq(1)
  end

  it "opens management after accepting a suspended classroom" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    restoration_path = classroom_operation_restoration_request_path(classroom)
    sign_in teacher
    get edit_classroom_path(classroom)
    notice = page.at_css("#classroom-suspension-notice")
    expect(notice.text).to include("Review")
    expect(notice.at_css("form[action='#{restoration_path}']")).to be_nil

    transfer = request_transfer(actor: admin)
    sign_in target
    get classrooms_path
    incoming = page.at_css("#received-classroom-transfers")
    profile_link = incoming.at_css("a[href='#{user_path(teacher)}']")
    expect(profile_link.text).to eq(I18n.t("classrooms.transfer.view_profile"))
    expect(profile_link["class"].split).to include("ui-button-secondary")
    expect(profile_link["target"]).to be_nil
    expect(incoming.at_css("h4").text).to eq(I18n.t("classrooms.transfer_requests.operation_after_acceptance.keep_title"))
    expect(incoming.text).to include(I18n.t("classrooms.transfer_requests.operation_after_acceptance.keep_description"))

    patch accept_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(classroom.reload).to be_operation_suspended
    expect(classroom.teacher).to eq(target)
    expect(classroom.lifecycle_events.teacher_transfer_requested.sole.transfer_request).to eq(transfer)
    expect(classroom.lifecycle_events.teacher_transferred.sole.transfer_request).to eq(transfer)
    expect(classroom.lifecycle_events.operation_restored).to be_empty

    notice = page.at_css("#classroom-suspension-notice")
    expect(notice.text).to include("Review", I18n.l(classroom.operation_suspended_at, format: :short),
      I18n.t("classrooms.restoration_request.description"))
    expect(notice.at_css("form[action='#{restoration_path}']")).to be_present
    expect(page.at_css("#classroom-close-settings")).to be_present
    sign_in teacher
    expect do
      post restoration_path, params: { expected_teacher_assignment_version: 2 }
    end.not_to change { classroom.reload.operation_restoration_requested_at }

    sign_in target
    post restoration_path, params: { expected_teacher_assignment_version: 2 }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(classroom.reload.operation_restoration_requested_at).to be_present
    expect(classroom).to be_operation_suspended
    expect(classroom.lifecycle_events.operation_restored).to be_empty
    follow_redirect!
    notice = page.at_css("#classroom-suspension-notice")
    expect(notice.at_css("form[action='#{restoration_path}']")).to be_nil
    expect(notice.text).to include("Review", I18n.t("classrooms.restoration_request.pending"))

    sign_in admin
    get admin_classroom_path(classroom)
    operations = page.at_css("#classroom_operation_moderation")
    restore_path = new_admin_classroom_operation_restoration_path(classroom)
    approval_label = I18n.t("classrooms.restoration_request.approve")
    expect(operations.text).to include(
      I18n.t("classrooms.restoration_request.title"), I18n.t("classrooms.statuses.pending_approval"), target.name,
      I18n.t("classrooms.restoration_request.approval_description")
    )
    expect(operations.at_css("time").text).to eq(I18n.l(classroom.operation_restoration_requested_at, format: :short))
    approval_link = operations.at_css("a[href='#{restore_path}']")
    expect(approval_link.text).to eq(approval_label)
    expect(approval_link["class"].split).to include("ui-button-primary")

    get restore_path
    expect(page.at_css("h1").text).to eq(approval_label)
    restore_action = admin_classroom_operation_restorations_path(classroom)
    form = page.at_css("form[action='#{restore_action}']")
    expect(form.at_css("input[type='submit']")["value"]).to eq(approval_label)
    expect(form.at_css("textarea[name='classroom_operation[reason]'][required]")).to be_present
    post restore_action, params: {
      expected_event_id: form.at_css("input[name='expected_event_id']")["value"],
      classroom_operation: { reason: "Reviewed" }
    }
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.reload).not_to be_operation_suspended
    expect(classroom.operation_restoration_requested_at).to be_nil
    expect(classroom.lifecycle_events.operation_restored.sole).to have_attributes(actor: admin, teacher: target)
  end

  it "shows automatic restoration to the receiving teacher and opens the classroom after acceptance" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    session_version = classroom.session_version
    transfer = request_transfer(actor: admin, restore_on_acceptance: true)
    sign_in target
    get classrooms_path
    incoming = page.at_css("#received-classroom-transfers")
    expect(incoming.at_css("h4").text).to eq(I18n.t("classrooms.transfer.restore_on_acceptance"))
    expect(incoming.text).to include(I18n.t("classrooms.transfer_requests.operation_after_acceptance.restore_description"))
    expect(incoming.at_css("form[action='#{accept_classroom_transfer_request_path(transfer)}']")["data-turbo-confirm"])
      .to eq(I18n.t("classrooms.transfer_requests.confirm_accept_with_restoration"))

    patch accept_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(classroom_path(classroom))
    expect(transfer.reload).to have_attributes(status: "accepted", processed_by: target)
    expect(classroom.reload).to have_attributes(teacher: target, teacher_assignment_version: 2, session_version:,
      current_status: :active, operation_suspended_at: nil, operation_suspension_reason: nil)
    expect(classroom.lifecycle_events.teacher_transferred.sole).to have_attributes(actor: admin, transfer_request: transfer)
    expect(classroom.lifecycle_events.operation_restored.sole).to have_attributes(actor: admin, teacher: target, cause: "transfer_accepted")
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it "leaves the classroom suspended when the recipient declines automatic restoration" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    transfer = request_transfer(actor: admin, restore_on_acceptance: true)
    sign_in target

    patch reject_classroom_transfer_request_path(transfer)
    expect(response).to redirect_to(classrooms_path)
    expect(transfer.reload).to be_rejected
    expect(classroom.reload).to be_operation_suspended
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.operation_restored).to be_empty
  end

  it "records a decline and prevents stale cancellation from changing the result" do
    transfer = request_transfer
    sign_in target
    patch reject_classroom_transfer_request_path(transfer)
    expect(response).to redirect_to(classrooms_path)
    expect(transfer.reload).to have_attributes(status: "rejected", processed_by: target)

    sign_in teacher
    patch cancel_classroom_transfer_request_path(transfer)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(transfer.reload).to be_rejected
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
  end

  it "lets the requesting teacher cancel from classroom settings" do
    transfer = request_transfer
    sign_in teacher
    patch cancel_classroom_transfer_request_path(transfer)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(transfer.reload).to have_attributes(status: "cancelled", processed_by: teacher)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
  end

  it "lets the administrator cancel a request from the suspended classroom management card" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    transfer = request_transfer(actor: admin, restore_on_acceptance: true)
    sign_in admin
    get admin_classroom_path(classroom)
    expect(page.at_css("#classroom_operation_moderation form[action='#{cancel_classroom_transfer_request_path(transfer)}']")).to be_present
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")).to be_nil
    patch cancel_classroom_transfer_request_path(transfer)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(transfer.reload).to have_attributes(status: "cancelled", processed_by: admin)
    expect(classroom.reload).to be_operation_suspended
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.operation_restored).to be_empty
  end

  it "explains a quota failure and leaves the request pending" do
    transfer = request_transfer
    Classroom::MAX_CLASSROOMS.times { create_classroom(target) }
    sign_in target

    patch accept_classroom_transfer_request_path(transfer)
    expect(response).to redirect_to(classrooms_path)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer_requests.capacity"))
    expect(transfer.reload).to be_pending
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
  end
end
