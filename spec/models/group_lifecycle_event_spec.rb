require "rails_helper"

RSpec.describe GroupLifecycleEvent, type: :model do
  it "defines the supported lifecycle event types and limits detail length" do
    expect(described_class.event_types).to eq(
      "opening_requested" => 0,
      "opening_approved" => 1,
      "operations_closed" => 2,
      "reactivation_requested" => 3,
      "reactivation_approved" => 4,
      "opening_rejected" => 5,
      "opening_cancelled" => 6,
      "reactivation_rejected" => 7,
      "reactivation_withdrawn" => 8,
      "operations_reactivated" => 9,
      "operations_closed_by_admin" => 10
    )

    event = described_class.new(detail: "a" * 501)
    expect(event).not_to be_valid
    expect(event.errors[:detail]).to be_present
  end

  it "rejects new direct closure and reactivation audit events" do
    group_admin = User.create!(name: "Owner", email: "retired-event-owner@example.com", password: "password123!")
    group = Group.create!(group_admin:, name: "Club", lifecycle_status: :active)

    %i[operations_reactivated operations_closed_by_admin].each do |event_type|
      event = group.lifecycle_events.build(actor: group_admin, event_type:)
      expect(event).not_to be_valid
      expect(event.errors.of_kind?(:event_type, :exclusion)).to be(true)
    end
  end

  it "allows only the pending opening snapshot exception to append-only updates" do
    group_admin = User.create!(name: "Group admin", email: "event-group_admin@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(group_admin: group_admin, name: "Pending", group_type: :public_group, application_purpose: "Initial")
    opening = group.lifecycle_events.create!(actor: group_admin, event_type: :opening_requested, detail: "Initial")
    closure = group.lifecycle_events.create!(actor: group_admin, event_type: :operations_closed, detail: "Old reason")

    expect(opening.update(detail: "Updated")).to be(true)
    expect(closure.update(detail: "Replacement")).to be(false)
    expect(closure.reload.detail).to eq("Old reason")
  end

  it "requires a rejection reason of at most 500 characters and freezes completed application details" do
    actor = User.create!(name: "Reviewer", email: "event-reviewer@example.com", password: "password123!", global_admin: true)
    group_admin = User.create!(name: "Applicant", email: "event-applicant@example.com", password: "password123!")
    group = Group.create!(group_admin:, name: "Application", application_purpose: "Read")
    opening = group.lifecycle_events.create!(actor: group_admin, event_type: :opening_requested, detail: "Read")
    rejection = described_class.new(group:, actor:, event_type: :opening_rejected)

    [ nil, "", "  ", "a" * 501 ].each do |reason|
      rejection.detail = reason
      expect(rejection).not_to be_valid
      expect(rejection.errors[:detail]).to be_present
    end
    rejection.detail = "a" * 500
    expect(rejection).to be_valid
    group.update!(lifecycle_status: :rejected)
    rejection.save!

    expect(rejection.update(detail: "Changed reason")).to be(false)
    expect(opening.update(detail: "Changed application")).to be(false)
    expect(rejection.reload.detail).to eq("a" * 500)
    expect(opening.reload.detail).to eq("Read")
  end

  it "validates and preserves the reason on reactivation rejection without requiring a withdrawal reason" do
    actor = User.create!(name: "Reviewer", email: "reactivation-event@example.com", password: "password123!", global_admin: true)
    group_admin = User.create!(name: "Applicant", email: "reactivation-applicant@example.com", password: "password123!")
    group = Group.create!(group_admin:, name: "Closed", lifecycle_status: :active)
    group.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    rejection = described_class.new(group:, actor:, event_type: :reactivation_rejected)

    [ nil, "", "  ", "a" * 501 ].each do |reason|
      rejection.detail = reason
      expect(rejection).not_to be_valid
      expect(rejection.errors[:detail]).to be_present
    end
    rejection.detail = "a" * 500
    rejection.save!
    expect(rejection.update(detail: "Replacement")).to be(false)
    expect(rejection.reload.detail).to eq("a" * 500)

    withdrawal = described_class.create!(group:, actor: group_admin, event_type: :reactivation_withdrawn)
    expect(withdrawal.detail).to be_nil
    expect(withdrawal.update(event_type: :reactivation_approved)).to be(false)
    expect(withdrawal.reload).to be_reactivation_withdrawn
  end
end
