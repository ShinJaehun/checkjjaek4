require "rails_helper"

RSpec.describe ClassroomLifecycleEvent, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-audit-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together") }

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
end
