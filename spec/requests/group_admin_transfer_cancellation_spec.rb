require "rails_helper"

RSpec.describe "Invalidating a pending internal group admin transfer", type: :request do
  let(:owner) { User.create!(name: "Owner", email: "group-transfer-cancel-owner@example.com", password: "password123!") }
  let(:target) { User.create!(name: "Target", email: "group-transfer-cancel-target@example.com", password: "password123!") }
  let(:group) { Group.create!(name: "Reading group", group_admin: owner, lifecycle_status: :active) }
  let!(:membership) { group.group_memberships.create!(user: target, status: :active) }
  let!(:transfer_request) do
    Groups::RequestAdminTransfer.new(group, actor: owner, target:, expected_admin_id: owner.id,
      expected_admin_transfer_version: group.admin_transfer_version).call!
  end

  it "cancels the request when the target leaves" do
    sign_in target
    delete group_group_membership_path(group, membership)

    expect(response).to redirect_to(groups_path)
    expect(transfer_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_membership_left")
    expect(transfer_request.events.automatically_cancelled.sole).to have_attributes(actor: target, authority: "member")
  end

  it "cancels the request when the current admin removes the target" do
    sign_in owner
    delete remove_group_group_membership_path(group, membership)

    expect(response).to redirect_to(group_members_path(group))
    expect(transfer_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_membership_removed")
    expect(transfer_request.events.automatically_cancelled.sole).to have_attributes(actor: owner, authority: "group_admin")
  end

  it "cancels the request when the current admin closes operations" do
    sign_in owner
    post group_closures_path(group), params: { group: { closure_reason: "The reading program finished" } }

    expect(response).to redirect_to(group_path(group))
    expect(group.reload).to be_inactive
    expect(transfer_request.reload).to have_attributes(status: "cancelled", cancellation_reason: "group_operations_closed")
    expect(transfer_request.events.automatically_cancelled.sole).to have_attributes(actor: owner, authority: "group_admin")
  end
end
