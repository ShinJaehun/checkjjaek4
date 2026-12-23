require "rails_helper"

RSpec.describe "Classroom account lifecycle integration" do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-account-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-account-admin@example.com", password: "password123!", global_admin: true) }

  def apply(name)
    Classrooms::Apply.new(Classroom.new(name:, application_purpose: "Read together"), actor: teacher).call!
  end

  def change(classroom, operation, actor: admin, reason: nil)
    Classrooms::ChangeLifecycle.new(classroom, actor:, operation:, reason:, expected_event_id: classroom.lifecycle_events.maximum(:id)).call!
  end

  def change_registration(action)
    Users::ChangeTeacherQualification.new(
      teacher, actor: admin, action:, expected_change_id: teacher.teacher_qualification_changes.maximum(:id)
    ).call!
  end

  it "revokes registration, suspends active classrooms and cancels pending applications without overwriting a prior suspension" do
    active = apply("Active")
    suspended = apply("Suspended")
    pending = apply("Pending")
    change(active, :approve)
    change(suspended, :approve)
    change(suspended, :suspend_operation, reason: "Existing reason")
    original_time = suspended.reload.operation_suspended_at

    change_registration(:revoke)

    expect(teacher.reload).not_to be_teacher
    expect(active.reload).to be_operation_suspended
    expect(active.current_suspension_event).to have_attributes(actor: admin, teacher:, cause: "teacher_registration_revoked")
    expect(pending.reload).to be_cancelled
    expect(pending.lifecycle_events.opening_cancelled.sole).to have_attributes(actor: admin, cause: "teacher_registration_revoked")
    expect(suspended.reload.operation_suspended_at).to eq(original_time)
    expect(suspended.operation_suspension_reason).to eq("Existing reason")
    expect(suspended.lifecycle_events.operation_suspended.count).to eq(1)
    expect { change(active, :restore_operation, reason: "Restore") }.to raise_error(Pundit::NotAuthorizedError)

    change_registration(:grant)
    expect(active.reload).to be_operation_suspended
    expect(suspended.reload).to be_operation_suspended
    change(active, :restore_operation, reason: "Registered again")
    expect(active.reload).not_to be_operation_suspended
  end

  it "suspends active classrooms on account suspension and preserves pending applications until the account is restored" do
    active = apply("Active")
    pending = apply("Pending")
    change(active, :approve)
    Users::SuspendAccount.new(teacher, actor: admin, public_reason: "other").call!
    expect(teacher.reload).to be_suspended
    expect(teacher).to be_teacher
    expect(active.reload).to be_operation_suspended
    expect(active.current_suspension_event).to have_attributes(actor: admin, cause: "account_suspended")
    expect(pending.reload).to be_pending_approval
    expect { change(pending, :approve) }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(active, :restore_operation, reason: "Restore") }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(active, :close, actor: teacher, reason: "Finished") }.to raise_error(Pundit::NotAuthorizedError)

    Users::RestoreAccount.new(teacher, actor: admin, public_reason: "Restored",
                              expected_action_id: teacher.current_suspension_action.id).call!
    expect(active.reload).to be_operation_suspended
    change(pending, :approve)
    expect(pending.reload).to be_active
    change(active, :restore_operation, reason: "Restored")
    expect(active.reload).not_to be_operation_suspended
  end

  it "blocks withdrawal until all active classrooms are closed, even after registration is revoked" do
    classroom = apply("Active")
    change(classroom, :approve)
    change_registration(:revoke)
    expect(classroom.reload).to be_operation_suspended

    expect {
      Users::WithdrawAccount.new(teacher, current_password: "password123!").call!
    }.to raise_error(Users::WithdrawAccount::ActiveClassroomTeacher) { |error| expect(error.classroom_names).to eq([ "Active" ]) }
    expect(teacher.reload).not_to be_withdrawn

    change(classroom, :close, actor: teacher, reason: "Finished")
    expect(classroom.reload).to be_inactive
    expect(classroom.closure_reason).to eq("Finished")
    Users::WithdrawAccount.new(teacher, current_password: "password123!").call!
    expect(teacher.reload).to be_withdrawn
    expect(classroom.reload.teacher_id).to eq(teacher.id)
    expect(classroom.lifecycle_events.operations_closed.sole.actor).to eq(teacher)
  end

  it "cancels pending applications on withdrawal while retaining terminal classrooms and historical teacher references" do
    pending = apply("Pending")
    rejected = apply("Rejected")
    cancelled = apply("Cancelled")
    change(rejected, :reject, reason: "Declined")
    change(cancelled, :cancel, actor: teacher)
    closed = apply("Closed")
    change(closed, :approve)
    change(closed, :close, actor: teacher, reason: "Finished")

    Users::WithdrawAccount.new(teacher, current_password: "password123!").call!
    expect(teacher.reload).to be_withdrawn
    expect(teacher).to be_teacher
    expect(pending.reload).to be_cancelled
    expect(pending.lifecycle_events.opening_cancelled.sole).to have_attributes(actor: teacher, cause: "account_withdrawn")
    expect(rejected.reload).to be_rejected
    expect(cancelled.reload).to be_cancelled
    expect(closed.reload).to be_inactive
    expect(teacher.taught_classrooms).to contain_exactly(pending, rejected, cancelled, closed)
  end

  it "rolls back teacher registration and suspension when the classroom audit write fails" do
    active = apply("Active")
    pending = apply("Pending")
    change(active, :approve)
    version = active.reload.session_version
    allow_any_instance_of(Classroom).to receive(:record_event!).and_raise(ActiveRecord::RecordInvalid.new(ClassroomLifecycleEvent.new))

    expect { change_registration(:revoke) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(teacher.reload).to be_teacher
    expect(teacher.teacher_qualification_changes).to be_empty
    expect(active.reload).not_to be_operation_suspended
    expect(active.session_version).to eq(version)
    expect(pending.reload).to be_pending_approval

    expect {
      Users::SuspendAccount.new(teacher, actor: admin, public_reason: "other").call!
    }.to raise_error(ActiveRecord::RecordInvalid)
    expect(teacher.reload).not_to be_suspended
    expect(ModerationAction.where(target: teacher)).to be_empty
    expect(active.reload).not_to be_operation_suspended
    expect(active.session_version).to eq(version)
  end

  it "rolls back withdrawal when cancelling a pending classroom cannot record its audit" do
    pending = apply("Pending")
    allow_any_instance_of(Classroom).to receive(:record_event!).and_raise(ActiveRecord::RecordInvalid.new(ClassroomLifecycleEvent.new))
    expect {
      Users::WithdrawAccount.new(teacher, current_password: "password123!").call!
    }.to raise_error(Users::WithdrawAccount::PendingClassroomCancellationFailed)
    expect(teacher.reload).not_to be_withdrawn
    expect(pending.reload).to be_pending_approval
    expect(pending.lifecycle_events.opening_cancelled).to be_empty
  end
end
