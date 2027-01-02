require "rails_helper"

RSpec.describe "Group admin transfer services" do
  let(:owner) { create_user("Owner") }
  let(:target) { create_user("Target") }
  let(:other) { create_user("Other") }
  let(:platform_admin) { create_user("Platform admin", global_admin: true) }
  let(:group) { Group.create!(name: "Reading group", group_admin: owner, lifecycle_status: :active) }
  let!(:target_membership) { group.group_memberships.create!(user: target, status: :active) }

  def create_user(name, **attributes)
    User.create!(name:, email: "group-transfer-service-#{name.parameterize}@example.com", password: "password123!", **attributes)
  end

  def request_transfer(actor: group.group_admin, recipient: target, expected_admin_transfer_version: group.admin_transfer_version)
    Groups::RequestAdminTransfer.new(group, actor:, target: recipient, expected_admin_id: group.group_admin_id,
      expected_admin_transfer_version:).call!
  end

  it "keeps the current admin until acceptance and links both role events without delivering legacy notifications" do
    post = owner.jjaeks.create!(group:, content: "Reading notes")
    request = request_transfer
    expect(group.reload.group_admin).to eq(owner)
    expect(request).to be_pending
    expect(request.events.sole).to have_attributes(event_type: "requested", actor: owner, authority: "group_admin")
    expect(Notifications::GroupLifecycleNotifier).not_to receive(:schedule)

    group.accept_admin_transfer!(request, by: target)

    expect(group.reload).to have_attributes(group_admin: target, admin_transfer_version: 1)
    expect(group.group_admin?(owner)).to be(false)
    expect(group.active_group_memberships.pluck(:user_id)).to contain_exactly(owner.id, target.id)
    expect(group.jjaeks).to contain_exactly(post)
    expect(request.reload).to have_attributes(status: "accepted", processed_by: target, processed_at: be_present)
    expect(request.events.accepted.sole).to have_attributes(actor: target, authority: "member", created_at: request.processed_at)
    expect(group.group_membership_events.where(admin_transfer_request: request)).to contain_exactly(
      have_attributes(event_type: "admin_role_revoked", user: owner, actor: target),
      have_attributes(event_type: "admin_role_granted", user: target, actor: target)
    )
  end

  it "rejects invalid requesters, outsiders, missing targets, non-active memberships, and self transfers" do
    pending = create_user("Pending")
    invited = create_user("Invited")
    group.group_memberships.create!(user: pending, status: :pending)
    group.group_memberships.create!(user: invited, status: :invited)

    expect { request_transfer(actor: target) }.to raise_error(Pundit::NotAuthorizedError)
    expect { request_transfer(actor: platform_admin) }.to raise_error(Pundit::NotAuthorizedError)
    [ nil, other, pending, invited, owner ].each do |recipient|
      expect { request_transfer(recipient:) }.to raise_error(Pundit::NotAuthorizedError)
    end
    expect(group.admin_transfer_requests).to be_empty
  end

  it "rejects service-account and group activity suspensions at creation" do
    target.update!(suspended_at: Time.current)
    expect { request_transfer }.to raise_error(Pundit::NotAuthorizedError)
    target.update!(suspended_at: nil)
    target_membership.update!(moderation_status: :activity_suspended)

    expect { request_transfer }.to raise_error(Pundit::NotAuthorizedError)
    expect(group.admin_transfer_requests).to be_empty
  end

  it "rechecks membership at acceptance even when a request is still pending" do
    request = request_transfer
    target_membership.update!(moderation_status: :activity_suspended)

    expect { group.accept_admin_transfer!(request, by: target) }.to raise_error(Pundit::NotAuthorizedError)
    expect(group.reload.group_admin).to eq(owner)
    expect(request.reload).to be_pending
    expect(request.events.pluck(:event_type)).to eq([ "requested" ])
  end

  it "rejects a second request and a second acceptance" do
    request = request_transfer
    expect { request_transfer }.to raise_error(Groups::RequestAdminTransfer::PendingRequest)

    group.accept_admin_transfer!(request, by: target)
    expect { group.accept_admin_transfer!(request, by: target) }.to raise_error(GroupAdminTransferRequest::StaleAction)
    expect(group.reload.admin_transfer_version).to eq(1)
    expect(request.events.accepted.count).to eq(1)
  end

  it "allows only the target to reject or accept and only the requester to cancel" do
    request = request_transfer
    expect { group.accept_admin_transfer!(request, by: other) }.to raise_error(Pundit::NotAuthorizedError)
    expect { request.reject!(by: owner) }.to raise_error(Pundit::NotAuthorizedError)
    expect { request.cancel!(by: target) }.to raise_error(Pundit::NotAuthorizedError)
    expect { request.cancel!(by: other) }.to raise_error(Pundit::NotAuthorizedError)
    expect(request.reload).to be_pending

    request.reject!(by: target)
    expect(request.reload).to have_attributes(status: "rejected", processed_by: target)
    expect(request.events.rejected.sole).to have_attributes(actor: target, authority: "member")
    expect { request.reject!(by: target) }.to raise_error(GroupAdminTransferRequest::StaleAction)

    request = request_transfer
    request.cancel!(by: owner)
    expect(request.reload).to have_attributes(status: "cancelled", processed_by: owner, cancellation_reason: nil)
    expect(request.events.cancelled.sole).to have_attributes(actor: owner, authority: "group_admin")
    expect { request.cancel!(by: owner) }.to raise_error(GroupAdminTransferRequest::StaleAction)
    expect(group.reload.group_admin).to eq(owner)
  end

  it "rejects confirmation from before an A to B to A transfer" do
    original_version = group.admin_transfer_version
    group.accept_admin_transfer!(request_transfer, by: target)
    return_request = request_transfer(actor: target, recipient: owner)
    group.accept_admin_transfer!(return_request, by: owner)

    expect(group.reload).to have_attributes(group_admin: owner, admin_transfer_version: original_version + 2)
    expect { request_transfer(expected_admin_transfer_version: original_version) }.to raise_error(GroupAdminTransferRequest::StaleAction)
    expect(group.admin_transfer_requests.pending).to be_empty
  end

  it "cancels pending requests on operation suspension and blocks creation while suspended or inactive" do
    request = request_transfer
    Groups::SuspendOperation.new(group, actor: platform_admin, public_reason: "other").call!

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "group_operation_suspended")
    expect(request.events.automatically_cancelled.sole).to have_attributes(actor: platform_admin, authority: "platform")
    expect { request_transfer }.to raise_error(Pundit::NotAuthorizedError)

    group.update!(operation_suspended_at: nil, lifecycle_status: :inactive, closure_reason: "Closed")
    expect { request_transfer }.to raise_error(Pundit::NotAuthorizedError)
    group.transfer_admin_to!(target, by: platform_admin)
    expect(group.reload).to have_attributes(group_admin: target, admin_transfer_version: 1)
  end

  it "retains the exact cause when a target loses membership through a ban" do
    request = request_transfer
    GroupMemberBans::Ban.new(target_membership, actor: owner, public_reason: "Club rules").call!

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_membership_banned")
    expect(request.events.automatically_cancelled.sole).to have_attributes(actor: owner, authority: "group_admin")
    expect(group.reload.group_admin).to eq(owner)
  end

  it "cancels an affected account's incoming and outgoing requests in the suspension transaction" do
    incoming = request_transfer
    other_group = Group.create!(name: "Another transfer group", group_admin: target, lifecycle_status: :active)
    other_group.group_memberships.create!(user: other, status: :active)
    outgoing = Groups::RequestAdminTransfer.new(other_group, actor: target, target: other, expected_admin_id: target.id,
      expected_admin_transfer_version: other_group.admin_transfer_version).call!

    Users::SuspendAccount.new(target, actor: platform_admin, public_reason: "other", internal_note: "Private").call!

    expect(incoming.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_account_suspended")
    expect(outgoing.reload).to have_attributes(status: "cancelled", cancellation_reason: "requester_account_suspended")
    expect(incoming.events.automatically_cancelled.sole).to have_attributes(actor: platform_admin, authority: "platform")
    expect(outgoing.events.automatically_cancelled.sole).to have_attributes(actor: platform_admin, authority: "platform")
    expect(other_group.reload.group_admin).to eq(target)
  end

  it "cancels a request when its target withdraws while retaining the audit attribution" do
    request = request_transfer
    Users::WithdrawAccount.new(target, current_password: "password123!").call!

    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_account_withdrawn",
      processed_by: target)
    expect(request.events.automatically_cancelled.sole).to have_attributes(actor: target, authority: "member")
    expect(target.reload).to be_withdrawn
    expect(GroupMembership.exists?(target_membership.id)).to be(false)
  end

  it "rolls back the role change, linked role events, and request status if the completion audit fails" do
    request = request_transfer
    events = request.events
    allow(request).to receive(:events).and_return(events)
    allow(events).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupAdminTransferEvent.new))

    expect { group.accept_admin_transfer!(request, by: target) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(group.reload).to have_attributes(group_admin: owner, admin_transfer_version: 0)
    expect(group.group_membership_events.where(admin_transfer_request: request)).to be_empty
    expect(request.reload).to have_attributes(status: "pending", processed_at: nil, processed_by: nil)
    expect(GroupAdminTransferEvent.where(admin_transfer_request: request).pluck(:event_type)).to eq([ "requested" ])
  end
end
