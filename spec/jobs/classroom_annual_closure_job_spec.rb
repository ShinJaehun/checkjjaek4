require "rails_helper"

RSpec.describe ClassroomAnnualClosureJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  let(:teacher) { User.create!(name: "Teacher", email: "classroom-annual-teacher@example.com", password: "password123!", teacher: true) }

  def active_classroom(name, approved_at:)
    Classroom.create!(teacher:, name:, description: "Read together", lifecycle_status: :active, approved_at:)
  end

  it "uses midnight KST on March 1 and catches up without closing classrooms approved at or after the boundary" do
    boundary = Time.utc(2027, 2, 28, 15, 0, 0)
    old = active_classroom("Old", approved_at: boundary - 1.second)
    suspended = active_classroom("Suspended", approved_at: boundary - 1.day)
    suspended.update!(operation_suspended_at: boundary - 1.hour, operation_suspension_reason: "Review")
    exact = active_classroom("Exact", approved_at: boundary)
    newer = active_classroom("Newer", approved_at: boundary + 1.minute)
    pending = Classroom.create!(teacher:, name: "Pending", description: "Read together")

    travel_to(boundary - 1.second) do
      described_class.perform_now
      expect(old.reload).to be_active
      expect(suspended.reload).to be_active
    end

    travel_to(boundary + 6.hours) do
      expect { described_class.perform_now }.to change(ClassroomLifecycleEvent, :count).by(2)
      expect(old.reload).to be_inactive
      expect(suspended.reload).to be_inactive
      expect(suspended.operation_suspension_reason).to eq("Review")
      expect(old.closed_at).to eq(Time.current)
      expect(old.lifecycle_events.automatically_closed.sole).to have_attributes(
        actor: nil, teacher:, cause: "annual_closure", detail: "annual_closure"
      )
      expect(exact.reload).to be_active
      expect(newer.reload).to be_active
      expect(pending.reload).to be_pending_approval
      expect { described_class.perform_now }.not_to change(ClassroomLifecycleEvent, :count)
    end
  end

  it "locks the new teacher and records the closure for them if the selected assignment was transferred" do
    boundary = Time.utc(2027, 2, 28, 15, 0, 0)
    classroom = active_classroom("Old", approved_at: boundary - 1.day)
    selected_classroom = Classroom.find(classroom.id)
    replacement = User.create!(name: "Replacement", email: "classroom-annual-replacement@example.com",
                               password: "password123!", teacher: true)
    request = Classrooms::RequestTransfer.new(classroom, actor: teacher, target_teacher: replacement,
      expected_teacher_id: teacher.id, expected_teacher_assignment_version: 1).call!
    Classrooms::Transfer.new(request, actor: replacement).call!

    due_classrooms = Classroom.where(id: classroom.id)
    allow(Classroom).to receive(:active).and_return(due_classrooms)
    allow(due_classrooms).to receive(:where).with(approved_at: kind_of(Range)).and_return(due_classrooms)
    allow(due_classrooms).to receive(:find_each).and_yield(selected_classroom)

    travel_to(boundary + 1.hour) { described_class.perform_now }

    expect(classroom.reload).to have_attributes(teacher: replacement, lifecycle_status: "inactive", teacher_assignment_version: 2)
    closure = classroom.lifecycle_events.automatically_closed.sole
    expect(closure.teacher).to eq(replacement)
    expect(Notification.find_by!(notifiable: closure).recipient).to eq(replacement)
  end
end
