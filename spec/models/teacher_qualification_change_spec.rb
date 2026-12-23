require "rails_helper"

RSpec.describe TeacherQualificationChange, type: :model do
  let(:actor) { User.create!(name: "Admin", email: "teacher-audit-admin@example.com", password: "password123!", global_admin: true) }
  let(:user) { User.create!(name: "Reader", email: "teacher-audit-reader@example.com", password: "password123!") }

  it "allows a missing memo while recording the required audit details" do
    change = described_class.create!(user:, actor:, action: :grant)
    expect(change.reload).to have_attributes(user:, actor:, action: "grant", reason: nil)
    expect(change.created_at).to be_present
  end

  it "requires a recognized action, target and actor" do
    change = described_class.new(user:, actor:, action: :suspend)
    expect(change).not_to be_valid
    expect(change.errors[:action]).to be_present

    change.assign_attributes(user: nil, actor: nil, action: :grant)
    expect(change).not_to be_valid
    expect(change.errors[:user]).to be_present
    expect(change.errors[:actor]).to be_present
  end

  it "preserves persisted audit rows" do
    change = described_class.create!(user:, actor:, action: :grant, reason: "School assignment")

    expect { change.update!(reason: "Replacement") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { change.update_columns(reason: "Replacement") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { change.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { change.delete }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect(change.reload.reason).to eq("School assignment")
  end
end
