require "rails_helper"

RSpec.describe "Internal group admin transfers", type: :request do
  let(:owner) { create_user("Owner") }
  let(:target) { create_user("Active reader", handle: "active_reader") }
  let(:other) { create_user("Other member") }
  let(:group) { Group.create!(name: "Readers", group_admin: owner, lifecycle_status: :active, group_type: :private_group) }
  let!(:membership) { group.group_memberships.create!(user: target, status: :active) }

  def create_user(name, **attributes)
    User.create!(name:, email: "internal-transfer-#{name.parameterize}@example.com", password: "password123!", **attributes)
  end

  def request_params(recipient = target)
    { target_id: recipient.id, expected_admin_id: group.group_admin_id, expected_admin_transfer_version: group.admin_transfer_version }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def candidate_names
    page.css("[data-admin-transfer-candidate] [data-admin-transfer-candidate-name]").map(&:text)
  end

  it "lists eligible club members by default and searches only their names and public addresses" do
    signed_up_at = 8.days.ago
    approved_at = 3.days.ago
    target.update!(created_at: signed_up_at)
    membership.update!(created_at: 4.days.ago)
    group.group_membership_events.create!(actor: owner, user: target, event_type: :approved, created_at: approved_at)
    group.group_memberships.create!(user: other, status: :active)
    inactive = create_user("Activity suspended reader")
    suspended = create_user("Account suspended reader", suspended_at: Time.current)
    applicant = create_user("Pending reader")
    invited = create_user("Invited reader")
    blocked = create_user("Banned reader")
    create_user("Outside reader", handle: "outside_reader")
    group.group_memberships.create!(user: inactive, status: :active, moderation_status: :activity_suspended)
    [ suspended, blocked ].each { |member| group.group_memberships.create!(user: member, status: :active) }
    group.group_memberships.create!(user: applicant, status: :pending)
    group.group_memberships.create!(user: invited, status: :invited)
    group.group_member_bans.create!(user: blocked)

    sign_in owner
    get new_group_admin_transfer_request_path(group)
    expect(candidate_names).to contain_exactly(target.name, other.name)
    expect(page.at_css("[data-admin-transfer-candidate] input")).to be_nil
    expect(page.css("[data-admin-transfer-joined-at]").map(&:text).join).to include(I18n.l(approved_at.to_date, format: :group_admin_transfer))
    expect(page.at_css(%([data-admin-transfer-candidate] a[href="#{user_path(target)}"][target="_blank"]))).to be_present
    expect(response.body).not_to include(target.email)

    [ "Active reader", "@active_reader", user_path(target) ].each do |query|
      post search_group_admin_transfer_requests_path(group), params: { q: query }
      expect(response).to have_http_status(:ok)
      expect(candidate_names).to eq([ target.name ])
    end

    [ "outside_reader", target.email ].each do |query|
      post search_group_admin_transfer_requests_path(group), params: { q: query }
      expect(candidate_names).to be_empty
      expect(page.text).to include(I18n.t("groups.internal_admin_transfer.no_matches"))
      expect(response.body).not_to include(target.email)
    end
  end

  it "shows an empty state without a candidate and rejects a now-ineligible selection" do
    sign_in owner
    get confirm_group_admin_transfer_requests_path(group, target_id: target.id)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("input[name='target_id']")["value"]).to eq(target.id.to_s)
    target.update!(suspended_at: Time.current)

    post group_admin_transfer_requests_path(group), params: request_params
    expect(response).to redirect_to(new_group_admin_transfer_request_path(group))
    expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.target_unavailable"))
    expect(group.admin_transfer_requests).to be_empty

    get confirm_group_admin_transfer_requests_path(group, target_id: target.id)
    expect(response).to redirect_to(new_group_admin_transfer_request_path(group))
    follow_redirect!
    expect(page.text).to include(I18n.t("groups.internal_admin_transfer.no_candidates"))
    expect(page.at_css("input[name='target_id']")).to be_nil
  end

  it "keeps requests private to their participants and lets the requester cancel from settings" do
    group.group_memberships.create!(user: other, status: :active)
    sign_in owner
    post group_admin_transfer_requests_path(group), params: request_params
    transfer = group.admin_transfer_requests.pending.sole
    expect(response).to redirect_to(edit_group_path(group))
    expect(group.reload.group_admin).to eq(owner)
    follow_redirect!
    pending = page.at_css("#pending-group-admin-transfer")
    expect(pending.text).to include(target.name, I18n.l(transfer.created_at, format: :long), I18n.t("groups.internal_admin_transfer.pending"))
    expect(pending.at_css("[data-transfer-status='pending']")).to be_present
    expect(pending.at_css(%(form[action="#{cancel_group_admin_transfer_request_path(transfer)}"]))["data-turbo-confirm"]).to be_present
    expect(page.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil

    get group_members_path(group)
    expect(page.at_css("#pending-group-admin-transfer")).to be_nil
    expect(page.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil

    expect do
      post group_admin_transfer_requests_path(group), params: request_params(other)
    end.not_to change(GroupAdminTransferRequest, :count)
    expect(response).to redirect_to(edit_group_path(group))
    expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.already_pending"))
    get new_group_admin_transfer_request_path(group)
    expect(response).to redirect_to(edit_group_path(group))

    patch accept_group_admin_transfer_request_path(transfer)
    expect(response).to have_http_status(:forbidden)
    sign_in other
    get groups_path
    expect(page.at_css("#received-group-admin-transfers")).to be_nil
    patch reject_group_admin_transfer_request_path(transfer)
    expect(response).to have_http_status(:not_found)

    sign_in target
    get groups_path
    received = page.at_css("#received-group-admin-transfers")
    expect(received.text).to include(group.name, owner.name, I18n.t("groups.internal_admin_transfer.accept_description"))
    expect(received.at_css(%(form[action="#{accept_group_admin_transfer_request_path(transfer)}"]))["data-turbo-confirm"]).to be_present
    expect(received.at_css(%(form[action="#{reject_group_admin_transfer_request_path(transfer)}"]))["data-turbo-confirm"]).to be_present
    patch cancel_group_admin_transfer_request_path(transfer)
    expect(response).to have_http_status(:forbidden)

    sign_in owner
    patch cancel_group_admin_transfer_request_path(transfer)
    expect(response).to redirect_to(edit_group_path(group))
    expect(transfer.reload).to have_attributes(status: "cancelled", processed_by: owner)
    expect(group.reload.group_admin).to eq(owner)
    follow_redirect!
    expect(page.at_css("#pending-group-admin-transfer")).to be_nil
    expect(page.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_present
  end

  it "lets the recipient decline, hides the processed request, and prevents another decision" do
    sign_in owner
    post group_admin_transfer_requests_path(group), params: request_params
    transfer = group.admin_transfer_requests.pending.sole

    sign_in target
    patch reject_group_admin_transfer_request_path(transfer)
    expect(response).to redirect_to(groups_path)
    expect(transfer.reload).to have_attributes(status: "rejected", processed_by: target)
    follow_redirect!
    expect(page.at_css("#received-group-admin-transfers")).to be_nil

    patch accept_group_admin_transfer_request_path(transfer)
    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.processed"))
    expect(group.reload.group_admin).to eq(owner)
    expect(transfer.events.rejected.count).to eq(1)
  end

  it "does not process an automatically cancelled request from a previous screen" do
    platform_admin = create_user("Moderator", global_admin: true)
    sign_in owner
    post group_admin_transfer_requests_path(group), params: request_params
    transfer = group.admin_transfer_requests.pending.sole
    Groups::SuspendOperation.new(group, actor: platform_admin, public_reason: "other").call!

    sign_in target
    patch accept_group_admin_transfer_request_path(transfer)
    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.automatically_cancelled"))
    expect(group.reload.group_admin).to eq(owner)
    expect(transfer.reload).to have_attributes(status: "cancelled", cancellation_reason: "group_operation_suspended")
  end

  it "blocks the owner from using the legacy immediate transfer and from creating a request after closure" do
    sign_in owner
    get new_group_admin_transfer_path(group)
    expect(response).to redirect_to(root_path)
    expect do
      post group_admin_transfers_path(group), params: { new_admin_id: target.id }
    end.not_to change(GroupMembershipEvent, :count)
    expect(response).to redirect_to(root_path)
    expect(group.reload.group_admin).to eq(owner)

    group.update!(lifecycle_status: :inactive, closure_reason: "Closed")
    get edit_group_path(group)
    expect(response).to have_http_status(:ok)
    expect(page.at_css("#group-admin-transfer-settings")).to be_nil
    expect(page.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil
    post group_admin_transfer_requests_path(group), params: request_params
    expect(response).to redirect_to(groups_path)
    expect(group.admin_transfer_requests).to be_empty
  end

  it "rejects confirmation data rendered before an A to B to A transfer" do
    sign_in owner
    get confirm_group_admin_transfer_requests_path(group, target_id: target.id)
    old_confirmation = %w[target_id expected_admin_id expected_admin_transfer_version].to_h do |field|
      [ field, page.at_css(%(input[name="#{field}"]))["value"] ]
    end

    platform_admin = create_user("Moderator", global_admin: true)
    group.transfer_admin_to!(target, by: platform_admin)
    group.transfer_admin_to!(owner, by: platform_admin)

    post group_admin_transfer_requests_path(group), params: old_confirmation
    expect(response).to redirect_to(new_group_admin_transfer_request_path(group))
    expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.stale"))
    expect(group.reload.group_admin).to eq(owner)
    expect(group.admin_transfer_requests).to be_empty
  end
end
