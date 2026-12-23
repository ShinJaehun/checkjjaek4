require "rails_helper"

RSpec.describe "Classroom lifecycle" do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-service-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-service-admin@example.com", password: "password123!", global_admin: true) }

  def apply(name = "Reading", actor: teacher)
    Classrooms::Apply.new(Classroom.new(name:, application_purpose: "Read together"), actor:).call!
  end

  def change(classroom, operation, actor:, reason: nil, expected_event_id: classroom.lifecycle_events.maximum(:id))
    Classrooms::ChangeLifecycle.new(classroom, actor:, operation:, reason:, expected_event_id:).call!
  end

  it "counts pending, active and suspended active classrooms and releases slots on each terminal transition" do
    first = apply("First")
    second = apply("Second")
    third = apply("Third")
    expect(first.lifecycle_events.sole).to have_attributes(event_type: "opening_requested", actor: teacher, teacher:, detail: "Read together")
    expect(first.student_login_token).to be_nil
    change(first, :approve, actor: admin)
    expect(first.reload.approved_at).to be_present
    expect(first.student_login_token).to match(/\A[A-Za-z0-9_-]{43}\z/)
    expect(first.ciphertext_for(:student_login_token)).not_to eq(first.student_login_token)
    change(first, :suspend_operation, actor: admin, reason: "Review")
    expect(first.reload).to be_operation_suspended

    expect { apply("Over limit") }.to raise_error(Pundit::NotAuthorizedError)
    expect(teacher.taught_classrooms.counted_towards_limit.count).to eq(3)

    change(second, :cancel, actor: teacher)
    expect(second.reload).to be_cancelled
    fourth = apply("Fourth")
    change(third, :reject, actor: admin, reason: "Clarify purpose")
    expect(third.reload).to be_rejected
    fifth = apply("Fifth")
    change(first, :close, actor: teacher, reason: "Finished")
    expect(first.reload).to be_inactive
    sixth = apply("Sixth")
    expect(teacher.taught_classrooms.counted_towards_limit).to contain_exactly(fourth, fifth, sixth)
    expect(first.lifecycle_events.order(:id).pluck(:event_type)).to eq(%w[opening_requested opening_approved operation_suspended operations_closed])
  end

  it "requires the applicant's current account state and teacher registration" do
    teacher.update!(teacher: false)
    expect { apply }.to raise_error(Pundit::NotAuthorizedError)
    teacher.update!(teacher: true, suspended_at: Time.current)
    expect { apply }.to raise_error(Pundit::NotAuthorizedError)
    teacher.update!(suspended_at: nil, withdrawn_at: Time.current)
    expect { apply }.to raise_error(Pundit::NotAuthorizedError)
    expect(Classroom.where(teacher:)).to be_empty
    expect(ClassroomLifecycleEvent.where(teacher:)).to be_empty
  end

  it "revalidates the aggregate limit at approval" do
    classroom = apply
    3.times do |index|
      Classroom.create!(teacher:, name: "Existing #{index}", application_purpose: "Read")
    end

    expect { change(classroom, :approve, actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    expect(classroom.reload).to be_pending_approval
    expect(classroom.lifecycle_events.pluck(:event_type)).to eq([ "opening_requested" ])
  end

  it "authorizes each transition and rejects a stale restore or repeated operation" do
    classroom = apply
    expect { change(classroom, :approve, actor: teacher) }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(classroom, :reject, actor: teacher, reason: "No") }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(classroom, :cancel, actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    change(classroom, :approve, actor: admin)
    expect(classroom.reload).to be_active
    expect { change(classroom, :cancel, actor: teacher) }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(classroom, :close, actor: admin, reason: "Finished") }.to raise_error(Pundit::NotAuthorizedError)
    expect { change(classroom, :suspend_operation, actor: teacher, reason: "Review") }.to raise_error(Pundit::NotAuthorizedError)

    change(classroom, :suspend_operation, actor: admin, reason: "First review")
    first_suspension = classroom.lifecycle_events.maximum(:id)
    change(classroom, :restore_operation, actor: admin, reason: "Reviewed")
    expect(classroom.reload.operation_suspended_at).to be_nil
    change(classroom, :suspend_operation, actor: admin, reason: "Second review")
    expect {
      change(classroom, :restore_operation, actor: admin, reason: "Stale", expected_event_id: first_suspension)
    }.to raise_error(Classrooms::ChangeLifecycle::StaleAction)
    expect(classroom.reload.operation_suspension_reason).to eq("Second review")
    expect(classroom.lifecycle_events.operation_restored.count).to eq(1)
  end

  it "rolls back a state transition when its audit detail is invalid" do
    classroom = apply
    expect { change(classroom, :reject, actor: admin, reason: " ") }.to raise_error(ActiveRecord::RecordInvalid)
    expect(classroom.reload).to be_pending_approval
    expect(classroom.lifecycle_events.count).to eq(1)

    change(classroom, :approve, actor: admin)
    change(classroom, :suspend_operation, actor: admin, reason: "Review")
    suspended_at = classroom.reload.operation_suspended_at
    expect { change(classroom, :restore_operation, actor: admin, reason: nil) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(classroom.reload.operation_suspended_at).to eq(suspended_at)
    expect(classroom.operation_suspension_reason).to eq("Review")
    expect(classroom.lifecycle_events.operation_restored).to be_empty
    expect { change(classroom, :close, actor: teacher, reason: "x" * 501) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(classroom.reload).to be_active
    expect(classroom.lifecycle_events.operations_closed).to be_empty
  end
end
