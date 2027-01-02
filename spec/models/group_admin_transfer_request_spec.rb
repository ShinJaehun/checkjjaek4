require "rails_helper"

RSpec.describe GroupAdminTransferRequest do
  let(:owner) { User.create!(name: "Owner", email: "group-transfer-model-owner@example.com", password: "password123!") }
  let(:target) { User.create!(name: "Target", email: "group-transfer-model-target@example.com", password: "password123!") }
  let(:group) { Group.create!(name: "Transfer group", group_admin: owner, lifecycle_status: :active) }

  it "enforces a single pending request at the database and allows another request after cancellation" do
    original = group.admin_transfer_requests.create!(requester: owner, target:, admin_transfer_version: 0)

    expect do
      described_class.transaction(requires_new: true) { original.dup.save! }
    end.to raise_error(ActiveRecord::RecordNotUnique)

    original.cancel!(by: owner)
    next_request = group.admin_transfer_requests.create!(requester: owner, target:, admin_transfer_version: 0)
    expect(group.admin_transfer_requests.pending.sole).to eq(next_request)
    expect(original.reload).to be_cancelled
  end

  it "requires an acceptance to record the target as processor at the database" do
    request = group.admin_transfer_requests.create!(requester: owner, target:, admin_transfer_version: 0)

    expect do
      described_class.transaction(requires_new: true) do
        request.update_columns(status: :accepted, processed_by_id: owner.id, processed_at: Time.current)
      end
    end.to raise_error(ActiveRecord::StatementInvalid, /group_admin_transfer_requests_valid_processing/)

    expect(request.reload).to be_pending
  end
end
