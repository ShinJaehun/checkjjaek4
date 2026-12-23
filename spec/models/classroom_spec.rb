require "rails_helper"

RSpec.describe Classroom, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-model@example.com", password: "password123!", teacher: true) }

  it "defaults to an approval-pending classroom and uses the eight existing brand colors" do
    classroom = described_class.create!(teacher:, name: "Reading", application_purpose: "Read together")
    expect(classroom).to be_pending_approval
    expect(classroom.brand_color).to eq("stone")
    expect(described_class::BRAND_COLORS).to eq(Group::BRAND_COLORS)
  end

  it "requires a name, purpose within 500 characters, and permitted color" do
    classroom = described_class.new(teacher:, name: "", application_purpose: "a" * 501, brand_color: "unknown")
    expect(classroom).not_to be_valid
    expect(classroom.errors).to include(:name, :application_purpose, :brand_color)
    classroom.application_purpose = " "
    expect(classroom).not_to be_valid
    expect(classroom.errors[:application_purpose]).to be_present
  end

  %i[rejected cancelled inactive].each do |status|
    it "does not allow a #{status} classroom to reopen" do
      attributes = { teacher:, name: "Finished", application_purpose: "Read together", lifecycle_status: status }
      if status == :inactive
        attributes.merge!(approved_at: 2.days.ago, closed_at: 1.day.ago, closure_reason: "Finished")
      end
      classroom = described_class.create!(attributes)

      expect(classroom.update(lifecycle_status: :active, approved_at: Time.current)).to be(false)
      expect(classroom.reload.lifecycle_status).to eq(status.to_s)
    end
  end

  it "preserves the current teacher reference until a teacher transfer is implemented" do
    classroom = described_class.create!(teacher:, name: "Reading", application_purpose: "Read together")
    other = User.create!(name: "Other teacher", email: "classroom-model-other@example.com", password: "password123!", teacher: true)

    expect(classroom.update(teacher: other)).to be(false)
    expect(classroom.reload.teacher).to eq(teacher)
  end
end
