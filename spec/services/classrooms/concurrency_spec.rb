require "rails_helper"

RSpec.describe "Concurrent classroom lifecycle changes" do
  self.use_transactional_tests = false

  before do
    suffix = SecureRandom.hex(6)
    @teacher = User.create!(name: "Teacher", email: "classroom-concurrent-teacher-#{suffix}@example.com", password: "password123!", teacher: true)
    @admin = User.create!(name: "Admin", email: "classroom-concurrent-admin-#{suffix}@example.com", password: "password123!", global_admin: true)
  end

  after do
    classroom_ids = Classroom.where(teacher_id: @teacher.id).ids
    event_ids = ClassroomLifecycleEvent.where(classroom_id: classroom_ids).ids
    Notification.where(notifiable_type: "ClassroomLifecycleEvent", notifiable_id: event_ids).delete_all
    ClassroomLifecycleEvent.where(id: event_ids).delete_all
    Classroom.where(id: classroom_ids).delete_all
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
end
