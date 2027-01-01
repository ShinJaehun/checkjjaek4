require "rails_helper"

RSpec.describe "Automatic classroom transfer cancellations" do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:target) { create_user("Target", teacher: true) }
  let(:admin) { create_user("Admin", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Readers", lifecycle_status: :active, approved_at: Time.current) }

  def create_user(name, **attributes)
    User.create!(name:, email: "transfer-cancellation-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def request_transfer(actor: teacher)
    Classrooms::RequestTransfer.new(classroom, actor:, target_teacher: target, expected_teacher_id: teacher.id,
      expected_teacher_assignment_version: 1, expected_suspension_event_id: classroom.current_suspension_event&.id).call!
  end

  def restore_classroom
    Classrooms::ChangeLifecycle.new(classroom, actor: admin, operation: :restore_operation, reason: "Reviewed",
      expected_event_id: classroom.latest_lifecycle_change_id).call!
  end

  def change_qualification(user, action)
    Users::ChangeTeacherQualification.new(user, actor: admin, action:,
      expected_change_id: user.teacher_qualification_changes.maximum(:id)).call!
  end

  it "cancels a pending request when a classroom closes, including system closure" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    request = request_transfer(actor: admin)
    classroom.close_operation!(actor: nil, reason: "annual_closure", cause: "annual_closure")

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "classroom_closed",
      processed_by: nil, processed_at: be_present)
    expect(classroom.reload).to have_attributes(lifecycle_status: "inactive", teacher:, teacher_assignment_version: 1)
  end

  it "cancels the teacher request on suspension and the platform request on restoration" do
    teacher_request = request_transfer
    classroom.suspend_operation!(actor: admin, reason: "Review")
    expect(teacher_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "classroom_suspended", processed_by: admin)

    admin_request = request_transfer(actor: admin)
    restore_classroom
    expect(admin_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "classroom_restored", processed_by: admin)
    expect { Classrooms::Transfer.new(teacher_request, actor: target).call! }.to raise_error(Classrooms::Transfer::StaleAction)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(request_transfer).to be_pending
  end

  it "accepts a closure confirmation issued before a pending transfer request was recorded" do
    expected_event_id = classroom.latest_lifecycle_change_id
    request = request_transfer
    Classrooms::ChangeLifecycle.new(classroom, actor: teacher, operation: :close, reason: "Finished",
      expected_event_id:).call!

    expect(classroom.reload).to be_inactive
    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "classroom_closed")
  end

  it "cancels the request when the requesting teacher loses qualification" do
    request = request_transfer
    change_qualification(teacher, :revoke)

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "requester_qualification_revoked", processed_by: admin)
    expect(classroom.reload).to be_operation_suspended
  end

  it "cancels requests to a teacher whose qualification is revoked and keeps them cancelled after it is restored" do
    request = request_transfer
    change_qualification(target, :revoke)
    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_qualification_revoked", processed_by: admin)
    change_qualification(target, :grant)

    expect { Classrooms::Transfer.new(request, actor: target).call! }.to raise_error(Classrooms::Transfer::StaleAction)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(request_transfer).to be_pending
  end

  it "cancels incoming requests when the target account is suspended" do
    request = request_transfer
    Users::SuspendAccount.new(target, actor: admin, public_reason: "other").call!

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_account_suspended", processed_by: admin)
    expect(classroom.reload).to have_attributes(teacher:, operation_suspended_at: nil)
  end

  it "cancels incoming requests when the target withdraws and preserves the request record" do
    request = request_transfer
    Users::WithdrawAccount.new(target, current_password: "password123!").call!

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_account_withdrawn", target_teacher: target)
    expect(target.reload).to be_withdrawn
  end

  it "cancels platform requests in the same save when administrator authority is removed" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    request = request_transfer(actor: admin)
    # The regular User validation disallows role changes. Exercise the save callback without adding a revocation route.
    admin.update_attribute!(:global_admin, false)

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "requester_admin_role_revoked")
    expect(classroom.reload).to be_operation_suspended
  end

  it "rolls back withdrawal and automatic cancellation together if a later withdrawal step fails" do
    request = request_transfer
    allow(target).to receive(:update!).and_raise(ActiveRecord::RecordInvalid)

    expect { Users::WithdrawAccount.new(target, current_password: "password123!").call! }.to raise_error(ActiveRecord::RecordInvalid)
    expect(target.reload).not_to be_withdrawn
    expect(request.reload).to have_attributes(status: "pending", processed_at: nil, cancellation_reason: nil)
  end
end
