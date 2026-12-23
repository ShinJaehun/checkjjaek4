require "rails_helper"

RSpec.describe ClassroomAnnualClosureJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  let(:teacher) { User.create!(name: "Teacher", email: "classroom-annual-teacher@example.com", password: "password123!", teacher: true) }

  def active_classroom(name, approved_at:)
    Classroom.create!(teacher:, name:, application_purpose: "Read together", lifecycle_status: :active, approved_at:)
  end

  it "uses midnight KST on March 1 and catches up without closing classrooms approved at or after the boundary" do
    boundary = Time.utc(2027, 2, 28, 15, 0, 0)
    old = active_classroom("Old", approved_at: boundary - 1.second)
    suspended = active_classroom("Suspended", approved_at: boundary - 1.day)
    suspended.update!(operation_suspended_at: boundary - 1.hour, operation_suspension_reason: "Review")
    exact = active_classroom("Exact", approved_at: boundary)
    newer = active_classroom("Newer", approved_at: boundary + 1.minute)
    pending = Classroom.create!(teacher:, name: "Pending", application_purpose: "Read together")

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
end
