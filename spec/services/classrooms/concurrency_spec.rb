require "rails_helper"

RSpec.describe "Concurrent classroom lifecycle changes" do
  self.use_transactional_tests = false

  before do
    suffix = SecureRandom.hex(6)
    @teacher = User.create!(name: "Teacher", email: "classroom-concurrent-teacher-#{suffix}@example.com", password: "password123!", teacher: true)
    @admin = User.create!(name: "Admin", email: "classroom-concurrent-admin-#{suffix}@example.com", password: "password123!", global_admin: true)
  end

  after do
    user_ids = [ @teacher, @replacement ].compact.map(&:id)
    classroom_ids = Classroom.where(teacher_id: user_ids).ids
    event_ids = ClassroomLifecycleEvent.where(classroom_id: classroom_ids).ids
    Notification.where(notifiable_type: "ClassroomLifecycleEvent", notifiable_id: event_ids).delete_all
    ClassroomLifecycleEvent.where(id: event_ids).delete_all
    ClassroomTransferRequest.where(classroom_id: classroom_ids).delete_all
    Classroom.where(id: classroom_ids).delete_all
    TeacherQualificationChange.where(user_id: user_ids).delete_all
    @replacement&.destroy!
    @teacher.destroy!
    @admin.update_column(:global_admin, false)
    @admin.destroy!
  end

  def simultaneous(*operations)
    ready = Queue.new
    start = Queue.new
    threads = operations.map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          operation.call
        end
      end
    end
    threads.size.times { ready.pop }
    threads.size.times { start << true }
    threads.map(&:value)
  end

  def setup_transfer
    @replacement = User.create!(name: "Replacement", email: "classroom-concurrent-target-#{SecureRandom.hex(6)}@example.com",
                                password: "password123!", teacher: true)
    Classroom.create!(teacher: @teacher, name: "Transfer candidate", lifecycle_status: :active, approved_at: Time.current)
  end

  def request_transfer(classroom_id, actor_id: @teacher.id)
    classroom = Classroom.find(classroom_id)
    Classrooms::RequestTransfer.new(classroom, actor: User.find(actor_id), target_teacher: User.find(@replacement.id),
      expected_teacher_id: @teacher.id, expected_teacher_assignment_version: 1,
      expected_suspension_event_id: classroom.current_suspension_event&.id).call!
  end

  def transfer_outcome(request_id)
    Classrooms::Transfer.new(ClassroomTransferRequest.find(request_id), actor: User.find(@replacement.id)).call!
    :transferred
  rescue Pundit::NotAuthorizedError, Classrooms::Transfer::StaleAction
    :transfer_rejected
  end

  it "allows only one of two simultaneous applications for the last slot" do
    2.times do |index|
      Classrooms::Apply.new(Classroom.new(name: "Existing #{index}", description: "Read"), actor: @teacher).call!
    end
    teacher_id = @teacher.id
    operations = 2.times.map do |index|
      lambda do
        Classrooms::Apply.new(
          Classroom.new(name: "Candidate #{index}", description: "Read"),
          actor: User.find(teacher_id)
        ).call!
        :applied
      rescue Pundit::NotAuthorizedError
        :rejected
      end
    end

    expect(simultaneous(*operations)).to contain_exactly(:applied, :rejected)
    expect(@teacher.taught_classrooms.counted_towards_limit.count).to eq(3)
    expect(ClassroomLifecycleEvent.where(teacher: @teacher).opening_requested.count).to eq(3)
  end

  it "serializes approval against withdrawal without leaving an active classroom for a withdrawn teacher" do
    classroom = Classrooms::Apply.new(Classroom.new(name: "Candidate", description: "Read"), actor: @teacher).call!
    classroom_id = classroom.id
    event_id = classroom.lifecycle_events.maximum(:id)
    admin_id = @admin.id
    teacher_id = @teacher.id

    approve = lambda do
      Classrooms::ChangeLifecycle.new(
        Classroom.find(classroom_id), actor: User.find(admin_id), operation: :approve, expected_event_id: event_id
      ).call!
      :approved
    rescue Pundit::NotAuthorizedError
      :approval_rejected
    end
    withdraw = lambda do
      Users::WithdrawAccount.new(User.find(teacher_id), current_password: "password123!").call!
      :withdrawn
    rescue Users::WithdrawAccount::ActiveClassroomTeacher
      :withdrawal_rejected
    end

    outcomes = simultaneous(approve, withdraw)
    if outcomes.include?(:approved)
      expect(outcomes).to contain_exactly(:approved, :withdrawal_rejected)
      expect(classroom.reload).to be_active
      expect(@teacher.reload).not_to be_withdrawn
      expect(classroom.lifecycle_events.order(:id).pluck(:event_type)).to eq(%w[opening_requested opening_approved])
    else
      expect(outcomes).to contain_exactly(:approval_rejected, :withdrawn)
      expect(classroom.reload).to be_cancelled
      expect(@teacher.reload).to be_withdrawn
      expect(classroom.lifecycle_events.order(:id).pluck(:event_type)).to eq(%w[opening_requested opening_cancelled])
    end
  end

  it "serializes application against withdrawal without leaving a pending classroom for a withdrawn teacher" do
    teacher_id = @teacher.id
    apply = lambda do
      Classrooms::Apply.new(
        Classroom.new(name: "Concurrent application", description: "Read"),
        actor: User.find(teacher_id)
      ).call!
      :applied
    rescue Pundit::NotAuthorizedError
      :application_rejected
    end
    withdraw = lambda do
      Users::WithdrawAccount.new(User.find(teacher_id), current_password: "password123!").call!
      :withdrawn
    end

    outcomes = simultaneous(apply, withdraw)
    expect(outcomes).to include(:withdrawn)
    expect(@teacher.reload).to be_withdrawn
    expect(@teacher.taught_classrooms.pending_approval).to be_empty
    if outcomes.include?(:applied)
      classroom = @teacher.taught_classrooms.sole
      expect(classroom).to be_cancelled
      expect(classroom.lifecycle_events.order(:id).pluck(:event_type)).to eq(%w[opening_requested opening_cancelled])
    else
      expect(outcomes).to contain_exactly(:application_rejected, :withdrawn)
      expect(@teacher.taught_classrooms).to be_empty
    end
  end

  it "creates one pending request when two submissions use the same assignment" do
    classroom = setup_transfer
    submit = lambda do
      request_transfer(classroom.id)
      :requested
    rescue Classrooms::RequestTransfer::PendingRequest
      :request_rejected
    end

    expect(simultaneous(submit, submit)).to contain_exactly(:requested, :request_rejected)
    expect(classroom.transfer_requests.pending.count).to eq(1)
    expect(classroom.reload).to have_attributes(teacher: @teacher, teacher_assignment_version: 1)
  end

  it "commits one transfer when the same request is accepted twice concurrently" do
    classroom = setup_transfer
    transfer_request = request_transfer(classroom.id)
    transfer = -> { transfer_outcome(transfer_request.id) }

    expect(simultaneous(transfer, transfer)).to contain_exactly(:transferred, :transfer_rejected)
    expect(classroom.reload).to have_attributes(teacher: @replacement, teacher_assignment_version: 2)
    expect(classroom.lifecycle_events.teacher_transferred.count).to eq(1)
  end

  it "commits either acceptance or direct cancellation of a pending request" do
    classroom = setup_transfer
    transfer_request = request_transfer(classroom.id)
    cancel = lambda do
      Classrooms::Transfer.new(ClassroomTransferRequest.find(transfer_request.id), actor: User.find(@teacher.id)).cancel!
      :cancelled
    rescue Classrooms::Transfer::StaleAction
      :cancellation_rejected
    end

    outcomes = simultaneous(cancel, -> { transfer_outcome(transfer_request.id) })
    if outcomes.include?(:cancelled)
      expect(outcomes).to contain_exactly(:cancelled, :transfer_rejected)
      expect(transfer_request.reload).to be_cancelled
      expect(classroom.reload).to have_attributes(teacher: @teacher, teacher_assignment_version: 1)
      expect(classroom.lifecycle_events.teacher_transferred).to be_empty
    else
      expect(outcomes).to contain_exactly(:cancellation_rejected, :transferred)
      expect(transfer_request.reload).to be_accepted
      expect(classroom.reload).to have_attributes(teacher: @replacement, teacher_assignment_version: 2)
      expect(classroom.lifecycle_events.teacher_transferred.count).to eq(1)
    end
  end

  it "serializes an application and an incoming transfer for the same remaining quota slot" do
    classroom = setup_transfer
    2.times { |n| Classrooms::Apply.new(Classroom.new(name: "Existing #{n}"), actor: @replacement).call! }
    transfer_request = request_transfer(classroom.id)
    apply = lambda do
      Classrooms::Apply.new(Classroom.new(name: "Concurrent application"), actor: User.find(@replacement.id)).call!
      :applied
    rescue Pundit::NotAuthorizedError
      :application_rejected
    end

    outcomes = simultaneous(apply, -> { transfer_outcome(transfer_request.id) })
    if outcomes.include?(:applied)
      expect(outcomes).to contain_exactly(:applied, :transfer_rejected)
      expect(classroom.reload).to have_attributes(teacher: @teacher, teacher_assignment_version: 1)
      expect(transfer_request.reload).to be_pending
    else
      expect(outcomes).to contain_exactly(:application_rejected, :transferred)
      expect(classroom.reload).to have_attributes(teacher: @replacement, teacher_assignment_version: 2)
    end
    expect(@replacement.taught_classrooms.counted_towards_limit.count).to eq(3)
  end

  it "serializes the transfer with revocation of the target teacher's qualification" do
    classroom = setup_transfer
    transfer_request = request_transfer(classroom.id)
    revoke = lambda do
      Users::ChangeTeacherQualification.new(User.find(@replacement.id), actor: User.find(@admin.id),
        action: :revoke, expected_change_id: nil).call!
      :revoked
    end

    outcomes = simultaneous(revoke, -> { transfer_outcome(transfer_request.id) })
    expect(outcomes).to include(:revoked)
    expect(@replacement.reload).not_to be_teacher
    if outcomes.include?(:transferred)
      expect(classroom.reload).to be_operation_suspended
      expect(classroom).to have_attributes(teacher: @replacement, teacher_assignment_version: 2)
      expect(classroom.current_suspension_event).to have_attributes(teacher: @replacement, cause: "teacher_registration_revoked")
    else
      expect(outcomes).to include(:transfer_rejected)
      expect(classroom.reload).to have_attributes(teacher: @teacher, teacher_assignment_version: 1, operation_suspended_at: nil)
      expect(transfer_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_qualification_revoked")
    end
  end

  it "serializes administrator transfer against restoring the same classroom" do
    classroom = setup_transfer
    classroom.suspend_operation!(actor: @admin, reason: "Review")
    transfer_request = request_transfer(classroom.id, actor_id: @admin.id)
    restore = Classrooms::ChangeLifecycle.new(Classroom.find(classroom.id), actor: User.find(@admin.id), operation: :restore_operation,
      reason: "Reviewed", expected_event_id: classroom.latest_lifecycle_change_id)
    restore_operation = lambda do
      restore.call!
      :restored
    rescue Classrooms::ChangeLifecycle::StaleAction
      :restore_rejected
    end

    outcomes = simultaneous(restore_operation, -> { transfer_outcome(transfer_request.id) })
    if outcomes.include?(:restored)
      expect(outcomes).to contain_exactly(:restored, :transfer_rejected)
      expect(classroom.reload).to have_attributes(teacher: @teacher, teacher_assignment_version: 1, operation_suspended_at: nil)
      expect(classroom.lifecycle_events.operation_restored.sole.teacher).to eq(@teacher)
      expect(transfer_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "classroom_restored")
    else
      expect(outcomes).to contain_exactly(:restore_rejected, :transferred)
      expect(classroom.reload).to be_operation_suspended
      expect(classroom).to have_attributes(teacher: @replacement, teacher_assignment_version: 2)
      expect(classroom.lifecycle_events.operation_restored).to be_empty
    end
  end
end
