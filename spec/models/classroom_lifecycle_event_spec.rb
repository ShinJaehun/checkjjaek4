require "rails_helper"

RSpec.describe ClassroomLifecycleEvent, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-audit-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", description: "Read together") }

  it "requires a human actor except for annual system closure and preserves the teacher snapshot" do
    event = described_class.new(classroom:, teacher:, event_type: :opening_requested, detail: "Read")
    expect(event).not_to be_valid
    expect(event.errors[:actor]).to be_present

    event = classroom.lifecycle_events.create!(
      teacher:, event_type: :automatically_closed, detail: "annual_closure", cause: "annual_closure"
    )
    expect(event.reload).to have_attributes(teacher:, actor: nil, event_type: "automatically_closed")
    expect(event.created_at).to be_present
  end

  it "keeps persisted audit entries append-only" do
    event = classroom.lifecycle_events.create!(teacher:, actor: teacher, event_type: :opening_requested, detail: "Original purpose")
    expect { event.update!(detail: "Replacement") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { event.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { event.delete }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect(event.reload.detail).to eq("Original purpose")
  end

  it "enforces transfer audit fields and assignment increments in the database" do
    replacement = User.create!(name: "Replacement", email: "classroom-audit-replacement@example.com", password: "password123!", teacher: true)
    row = { classroom_id: classroom.id, teacher_id: replacement.id, previous_teacher_id: teacher.id, actor_id: teacher.id,
            event_type: :teacher_transferred, transfer_authority: "classroom", previous_teacher_assignment_version: 1,
            teacher_assignment_version: 2, created_at: Time.current }

    [ { teacher_assignment_version: 3 }, { previous_teacher_id: nil }, { actor_id: replacement.id },
      { event_type: :opening_approved } ].each do |invalid_fields|
      expect {
        described_class.transaction(requires_new: true) { described_class.insert_all!([ row.merge(invalid_fields) ]) }
      }.to raise_error(ActiveRecord::StatementInvalid, /classroom_lifecycle_events_valid_transfer/)
    end
  end
end
