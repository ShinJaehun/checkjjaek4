require "rails_helper"

RSpec.describe "Group memberships", type: :request do
  let!(:group_admin) { User.create!(name: "Group admin", email: "group-memberships-group_admin@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:member) { User.create!(name: "Member", email: "group-memberships-member@example.com", password: "password123!", password_confirmation: "password123!") }

  it "joins a public group immediately" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    sign_in member

    expect {
      post group_group_memberships_path(group)
    }.to change(GroupMembership, :count).by(1)

    expect(group.group_memberships.find_by(user: member)).to be_active
  end

  it "creates a pending request for an approval group" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    sign_in member

    post group_group_memberships_path(group)

    expect(group.group_memberships.find_by(user: member)).to be_pending
  end

  it "blocks participation and group-admin membership mutations during group operation suspension" do
    admin = User.create!(name: "Global admin", email: "membership-operation-admin@example.com", password: "password123!", global_admin: true)
    public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Public suspended", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Approval suspended", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private suspended", group_type: :private_group)
    pending = approval_group.group_memberships.create!(user: member, status: :pending)
    invitee = User.create!(name: "Invitee", email: "membership-operation-invitee@example.com", password: "password123!")
    invitation = private_group.group_memberships.create!(user: invitee, status: :invited)
    [ public_group, approval_group, private_group ].each do |group|
      Groups::SuspendOperation.new(group, actor: admin, public_reason: "other").call!
    end

    sign_in member
    expect { post group_group_memberships_path(public_group) }.not_to change(GroupMembership, :count)
    sign_in invitee
    patch accept_group_group_membership_path(private_group, invitation)
    expect(invitation.reload).to be_invited

    sign_in group_admin
    patch group_group_membership_path(approval_group, pending)
    expect(pending.reload).to be_pending
    expect {
      post invite_group_group_memberships_path(private_group), params: { user_id: member.id }
    }.not_to change(GroupMembership, :count)
  end

  it "allows leave, join-request cancellation, and invitation decline during operation suspension" do
    admin = User.create!(name: "Global admin", email: "membership-operation-cleanup-admin@example.com", password: "password123!", global_admin: true)
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Leave suspended", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Cancel suspended", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Decline suspended", group_type: :private_group)
    active_membership = active_group.group_memberships.create!(user: member, status: :active)
    pending_membership = approval_group.group_memberships.create!(user: member, status: :pending)
    invitation = private_group.group_memberships.create!(user: member, status: :invited)
    [ active_group, approval_group, private_group ].each do |group|
      Groups::SuspendOperation.new(group, actor: admin, public_reason: "other").call!
    end
    sign_in member

    delete group_group_membership_path(active_group, active_membership)
    delete group_group_membership_path(approval_group, pending_membership)
    delete decline_group_group_membership_path(private_group, invitation)

    expect(GroupMembership.where(id: [ active_membership.id, pending_membership.id, invitation.id ])).to be_empty
  end

  it "does not create duplicate memberships or requests" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    group.group_memberships.create!(user: member, status: :pending)
    sign_in member

    expect {
      post group_group_memberships_path(group)
    }.not_to change(GroupMembership, :count)
  end

  it "does not expose a private group through nested membership create" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    sign_in member

    expect {
      post group_group_memberships_path(group)
    }.not_to change(GroupMembership, :count)

    expect(response).to have_http_status(:not_found)
  end

  it "does not expose a private group through nested membership update" do
    private_member = User.create!(name: "Private member", email: "private-group-member@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    membership = group.group_memberships.create!(user: private_member, status: :pending)
    sign_in member

    patch group_group_membership_path(group, membership)

    expect(response).to have_http_status(:not_found)
    expect(flash[:alert]).not_to eq(I18n.t("group_memberships.alerts.stale_action"))
    expect(membership.reload).to be_pending
  end

  it "does not expose a private group through nested membership destroy" do
    private_member = User.create!(name: "Private member", email: "private-group-member-destroy@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    membership = group.group_memberships.create!(user: private_member, status: :active)
    sign_in member

    expect {
      delete group_group_membership_path(group, membership)
    }.not_to change(GroupMembership, :count)

    expect(response).to have_http_status(:not_found)
  end

  it "lets the group_admin approve a pending request" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user: member, status: :pending)
    sign_in group_admin

    patch group_group_membership_path(group, membership)

    expect(membership.reload).to be_active
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(group_members_path(group))
  end

  it "does not let another user approve a pending request" do
    other_user = User.create!(name: "Other", email: "membership-approver@example.com", password: "password123!", password_confirmation: "password123!")
    Group.create!(lifecycle_status: :active, group_admin: other_user, name: "Other group", group_type: :approval_group)
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user: member, status: :pending)
    sign_in other_user

    patch group_group_membership_path(group, membership)

    expect(membership.reload).to be_pending
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
  end

  it "does not approve an active membership again" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    sign_in group_admin

    patch group_group_membership_path(group, membership)

    expect(response).to redirect_to(root_path)
    expect(membership.reload).to be_active
  end

  describe "membership changes before the group lock is acquired" do
    [ :accept, :decline, :revoke ].each do |action|
      it "rejects #{action} when the invitation has already been accepted" do
        group = Group.create!(lifecycle_status: :active, group_admin:, name: "Concurrent invitation", group_type: :private_group)
        invitation = group.group_memberships.create!(user: member, status: :invited)
        sign_in(action == :revoke ? group_admin : member)

        allow_any_instance_of(Group).to receive(:with_lock).and_wrap_original do |original, &block|
          invitation.update!(status: :active)
          original.call(&block)
        end

        counts = [ GroupMembership.count, GroupMembershipEvent.count, Notification.count, GroupMembershipRemoval.count ]

        case action
        when :accept
          patch accept_group_group_membership_path(group, invitation)
        when :decline
          delete decline_group_group_membership_path(group, invitation)
        when :revoke
          delete revoke_group_group_membership_path(group, invitation)
        end

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
        expect(invitation.reload).to be_active
        expect([ GroupMembership.count, GroupMembershipEvent.count, Notification.count, GroupMembershipRemoval.count ]).to eq(counts)
      end
    end

    it "handles an invitation deleted before locking without recording an acceptance" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Revoked before lock", group_type: :private_group)
      invitation = group.group_memberships.create!(user: member, status: :invited)
      sign_in member
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      allow_any_instance_of(Group).to receive(:with_lock).and_wrap_original do |original, &block|
        invitation.destroy!
        original.call(&block)
      end

      patch accept_group_group_membership_path(group, invitation)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(GroupMembership.exists?(invitation.id)).to be(false)
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "records leaving rather than cancellation when a join request was approved before locking" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Approved before lock", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      sign_in member
      notification_count = Notification.count

      allow_any_instance_of(Group).to receive(:with_lock).and_wrap_original do |original, &block|
        membership.active!
        original.call(&block)
      end

      expect {
        delete group_group_membership_path(group, membership)
      }.to change(GroupMembershipEvent, :count).by(1)

      expect(response).to redirect_to(groups_path)
      expect(flash[:notice]).to eq(I18n.t("group_memberships.notices.left"))
      expect(GroupMembership.exists?(membership.id)).to be(false)
      expect(group.group_membership_events.order(:id).last).to have_attributes(event_type: "left", user_id: member.id, actor_id: member.id)
      expect(Notification.count).to eq(notification_count)
    end
  end

  describe "stale membership management mutations" do
    it "redirects a stale approval without side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Stale approval", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      membership_id = membership.id
      membership.destroy!
      sign_in group_admin

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      patch group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "redirects a stale rejection without side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Stale rejection", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      membership_id = membership.id
      membership.destroy!
      sign_in group_admin

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete reject_group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "redirects a stale revocation to member management without restoring profile context or creating side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Stale revocation", group_type: :private_group)
      membership = group.group_memberships.create!(user: member, status: :invited)
      membership_id = membership.id
      membership.destroy!
      sign_in group_admin

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete revoke_group_group_membership_path(group, membership_id), params: { return_context: "profile" }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "redirects a stale removal without side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Stale removal", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      membership_id = membership.id
      membership.destroy!
      sign_in group_admin

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete remove_group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "treats a membership ID from another group as stale without mutating it" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Current group", group_type: :public_group)
      other_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Other group", group_type: :public_group)
      other_membership = other_group.group_memberships.create!(user: member, status: :active)
      sign_in group_admin

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete remove_group_group_membership_path(group, other_membership)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(other_membership.reload).to be_active
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end
  end

  describe "stale membership destroy" do
    it "redirects a deleted pending request without side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Stale request", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      membership_id = membership.id
      membership.destroy!
      sign_in member

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "redirects a deleted active membership without side effects" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Stale public membership", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      membership_id = membership.id
      membership.destroy!
      sign_in member

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "treats another group's membership ID as stale without mutating it" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Current public group", group_type: :public_group)
      other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other public group", group_type: :public_group)
      other_membership = other_group.group_memberships.create!(user: member, status: :active)
      sign_in member

      event_count = GroupMembershipEvent.count
      notification_count = Notification.count
      removal_count = GroupMembershipRemoval.count
      membership_count = GroupMembership.count

      delete group_group_membership_path(group, other_membership)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))
      expect(other_membership.reload).to be_active
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
      expect(GroupMembershipRemoval.count).to eq(removal_count)
      expect(GroupMembership.count).to eq(membership_count)
    end

    it "keeps a private group outside the policy scope after membership deletion" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Stale private group", group_type: :private_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      membership_id = membership.id
      membership.destroy!
      sign_in member

      delete group_group_membership_path(group, membership_id)

      expect(response).to have_http_status(:not_found)
      expect(flash[:alert]).not_to eq(I18n.t("group_memberships.alerts.stale_action"))
    end
  end

  it "lets a user cancel their own pending request" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user: member, status: :pending)
    sign_in member

    expect {
      delete group_group_membership_path(group, membership)
    }.to change(GroupMembership, :count).by(-1)
  end

  it "lets a regular member leave" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    sign_in member

    get group_path(group)
    page = Nokogiri::HTML(response.body)
    path = group_group_membership_path(group, membership)
    form = page.at_css("form[action='#{path}']")
    button = form.at_css("button")
    expect(button.text.strip).to eq(I18n.t("group_memberships.actions.leave"))
    expect(button["class"].split).to include("border-red-200", "text-red-700")
    expect(form.at_css("input[name='_method']")["value"]).to eq("delete")

    expect {
      delete path
    }.to change(GroupMembership, :count).by(-1)
  end

  it "lets an activity-suspended member leave and preserves moderation history" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Suspended leave", group_type: :public_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    GroupMemberships::SuspendActivity.new(membership, actor: group_admin, public_reason: "Community rule").call!
    suspension = membership.current_activity_suspension_action
    sign_in member

    expect {
      delete group_group_membership_path(group, membership)
    }.to change(GroupMembership, :count).by(-1)
    expect(ModerationAction.find(suspension.id)).to have_attributes(
      target_type: "GroupMembership",
      target_id: membership.id
    )
  end

  it "allows membership flows again after an ordinary membership ends" do
    public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Rejoin public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Reapply approval", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Reinvite private", group_type: :private_group)

    public_membership = public_group.group_memberships.create!(user: member, status: :active)
    approval_membership = approval_group.group_memberships.create!(user: member, status: :active)
    private_membership = private_group.group_memberships.create!(user: member, status: :active)
    member.jjaeks.create!(group: approval_group, content: "My old reading notes")
    group_admin.jjaeks.create!(group: approval_group, content: "Other reader notes")

    sign_in group_admin
    delete remove_group_group_membership_path(public_group, public_membership)
    delete remove_group_group_membership_path(approval_group, approval_membership)
    delete remove_group_group_membership_path(private_group, private_membership)
    expect(GroupMembershipRemoval.where(user: member).count).to eq(3)

    sign_in member
    get group_path(public_group)
    join_form = Nokogiri::HTML(response.body).at_css("form[action='#{group_group_memberships_path(public_group)}']")
    expect(join_form.text).to include(I18n.t("group_memberships.actions.join"))
    post join_form["action"]

    get group_path(approval_group.id)
    expect(response.body).to include("My old reading notes")
    expect(Nokogiri::HTML(response.body).at_css("#group-cleanup-heading h1").text).to eq(approval_group.name)
    expect(response.body).not_to include("Other reader notes")
    request_path = group_group_memberships_path(approval_group.id)
    request_form = Nokogiri::HTML(response.body).at_css("form[action='#{request_path}']")
    expect(request_form.text).to include(I18n.t("group_memberships.actions.request"))
    post request_form["action"]
    expect(public_group.group_memberships.find_by!(user: member)).to be_active
    expect(approval_group.group_memberships.find_by!(user: member)).to be_pending
    expect(GroupMembershipRemoval.exists?(group: public_group, user: member)).to be(false)
    expect(GroupMembershipRemoval.exists?(group: approval_group, user: member)).to be(true)

    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.text).to include(I18n.t("group_memberships.statuses.pending"))
    expect(page.at_css("form[action='#{request_path}']")).to be_nil
    pending = approval_group.group_memberships.find_by!(user: member)
    cancel_form = page.at_css("form[action='#{group_group_membership_path(approval_group.id, pending)}']")
    expect(cancel_form.text).to include(I18n.t("group_memberships.actions.cancel"))
    delete cancel_form["action"]
    expect(approval_group.group_memberships.exists?(user: member)).to be(false)
    expect(GroupMembershipRemoval.exists?(group: approval_group, user: member)).to be(true)

    get group_path(approval_group.id)
    expect(Nokogiri::HTML(response.body).at_css("form[action='#{request_path}']")).to be_present
    post request_path
    sign_in group_admin
    patch group_group_membership_path(approval_group, approval_group.group_memberships.find_by!(user: member))
    expect(GroupMembershipRemoval.exists?(group: approval_group, user: member)).to be(false)

    get user_path(member)
    invite_form = Nokogiri::HTML(response.body).at_css("form[action='#{invite_group_group_memberships_path(private_group)}']")
    expect(invite_form.at_css("input[name='user_id']")["value"]).to eq(member.id.to_s)
    expect {
      post invite_form["action"], params: { user_id: member.id, return_context: "profile" }
    }.to change(GroupMembership, :count).by(1)
    invitation = private_group.group_memberships.find_by!(user: member)
    expect(invitation).to be_invited
    expect(GroupMembershipRemoval.exists?(group: private_group, user: member)).to be(true)

    sign_in member
    patch accept_group_group_membership_path(private_group, invitation)
    expect(invitation.reload).to be_active
    expect(GroupMembershipRemoval.exists?(group: private_group, user: member)).to be(false)

    delete group_group_membership_path(private_group, invitation)
    expect(GroupMembershipRemoval.exists?(group: private_group, user: member)).to be(false)
    get group_path(private_group)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("groups.restricted_content.empty"))
    expect(Nokogiri::HTML(response.body).at_css("#group-cleanup-heading h1").text).to eq(private_group.name)
    expect(response.body).not_to include(group_admin.name)
  end

  it "does not let the group_admin leave" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    membership = group.group_memberships.find_by!(user: group_admin)
    sign_in group_admin

    expect {
      delete group_group_membership_path(group, membership)
    }.not_to change(GroupMembership, :count)

    expect(response).to redirect_to(root_path)
  end

  it "does not let a user destroy another user's membership" do
    other_user = User.create!(name: "Other", email: "membership-other@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    sign_in other_user

    expect {
      delete group_group_membership_path(group, membership)
    }.not_to change(GroupMembership, :count)
  end

  describe "private group invitations" do
    let(:group) { Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group) }

    it "lets the group_admin invite a user without granting group access" do
      group
      sign_in group_admin

      expect {
        post invite_group_group_memberships_path(group), params: { user_id: member.id }
      }.to change(GroupMembership, :count).by(1)

      invitation = group.group_memberships.find_by!(user: member)
      expect(invitation).to be_invited
      expect(response).to redirect_to(group_members_path(group))

      sign_in member
      get group_path(group)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
    end

    it "omits opted-out users from profile invitations and blocks direct invitations" do
      group
      member.update!(accepts_group_invitations: false)
      sign_in group_admin

      get user_path(member)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(form[action="#{invite_group_group_memberships_path(group)}"]))).to be_nil

      expect {
        post invite_group_group_memberships_path(group), params: { user_id: member.id }
      }.not_to change(GroupMembership, :count)
      expect(group.group_memberships.find_by(user: member)).to be_nil
    end

    it "blocks duplicate and self invitations" do
      group.group_memberships.create!(user: member, status: :invited)
      sign_in group_admin

      expect {
        post invite_group_group_memberships_path(group), params: { user_id: member.id }
        post invite_group_group_memberships_path(group), params: { user_id: group_admin.id }
      }.not_to change(GroupMembership, :count)
    end

    it "blocks invitations by members and in public or approval groups" do
      regular_member = User.create!(name: "Regular", email: "regular-inviter@example.com", password: "password123!", password_confirmation: "password123!")
      group.group_memberships.create!(user: regular_member, status: :active)
      sign_in regular_member

      expect {
        post invite_group_group_memberships_path(group), params: { user_id: member.id }
      }.not_to change(GroupMembership, :count)

      sign_in group_admin
      %i[public_group approval_group].each do |group_type|
        discoverable_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: group_type.to_s, group_type: group_type)
        expect {
          post invite_group_group_memberships_path(discoverable_group), params: { user_id: member.id }
        }.not_to change(GroupMembership, :count)
      end
    end

    it "does not let another user accept an invitation" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      other = User.create!(name: "Other invitee", email: "other-invitee@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in other
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      patch accept_group_group_membership_path(group, invitation)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(invitation.reload).to be_invited
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "redirects a deleted invitation accept without side effects" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      invitation_id = invitation.id
      invitation.destroy!
      sign_in member
      membership_count = GroupMembership.count
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      patch accept_group_group_membership_path(group, invitation_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(GroupMembership.count).to eq(membership_count)
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "redirects a deleted invitation decline without side effects" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      invitation_id = invitation.id
      invitation.destroy!
      sign_in member
      membership_count = GroupMembership.count
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      delete decline_group_group_membership_path(group, invitation_id)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(GroupMembership.count).to eq(membership_count)
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "uses Pundit for an already accepted invitation" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      invitation.update!(status: :active)
      updated_at = invitation.updated_at
      sign_in member
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      patch accept_group_group_membership_path(group, invitation)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(flash[:alert]).not_to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(invitation.reload).to be_active
      expect(invitation.updated_at).to eq(updated_at)
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "uses Pundit for declining an already accepted invitation" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      invitation.update!(status: :active)
      sign_in member
      membership_count = GroupMembership.count
      event_count = GroupMembershipEvent.count
      notification_count = Notification.count

      delete decline_group_group_membership_path(group, invitation)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(flash[:alert]).not_to eq(I18n.t("group_memberships.alerts.stale_invitation"))
      expect(invitation.reload).to be_active
      expect(GroupMembership.count).to eq(membership_count)
      expect(GroupMembershipEvent.count).to eq(event_count)
      expect(Notification.count).to eq(notification_count)
    end

    it "does not grant Jjaek access before an invitation is accepted" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      jjaek = group_admin.jjaeks.create!(group: group, content: "Private club activity")
      sign_in member

      get jjaek_path(jjaek)

      expect(response).to have_http_status(:not_found)
      expect(invitation.reload).to be_invited
    end

    it "lets the invitee accept and then access the group and its Jjaek" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      jjaek = group_admin.jjaeks.create!(group: group, content: "Private club activity")
      sign_in member
      patch accept_group_group_membership_path(group, invitation)

      expect(invitation.reload).to be_active
      expect(response).to redirect_to(group_path(group))

      get group_path(group)
      expect(response).to have_http_status(:ok)

      get jjaek_path(jjaek)
      expect(response).to have_http_status(:ok)
    end

    it "lets only the invitee decline" do
      invitation = group.group_memberships.create!(user: member, status: :invited)
      other = User.create!(name: "Other decliner", email: "other-decliner@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in other

      expect {
        delete decline_group_group_membership_path(group, invitation)
      }.not_to change(GroupMembership, :count)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_invitation"))

      sign_in member
      expect {
        delete decline_group_group_membership_path(group, invitation)
      }.to change(GroupMembership, :count).by(-1)
    end
  end


  describe "group_admin membership management" do
    it "lets the group admin suspend and restore member activity with audit history" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Activity moderation", group_type: :private_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      sign_in group_admin

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      member_card = page.at_css("#group_membership_#{membership.id}")
      management = member_card.at_css("[data-member-management]")
      activity_link = management.at_css("a[href='#{new_group_group_membership_activity_suspension_path(group, membership)}']")
      removal_form = management.at_css(%(form[action="#{remove_group_group_membership_path(group, membership)}"]))
      ban_link = management.at_css("a[href='#{new_group_group_membership_member_ban_path(group, membership)}']")

      expect(management.css("[data-member-action]").map { |action| action["data-member-action"] }).to eq(
        %w[suspend_activity remove ban_from_group]
      )
      expect(management.text).to include("활동 정지", "내보내기", "동아리 이용 제한")
      expect(management.css("details, summary")).to be_empty
      expect(management.text).not_to include(
        "회원 자격은 유지하고 동아리 활동만 정지합니다.",
        "동아리에서 내보냅니다. 다시 가입할 수 있습니다.",
        "동아리에서 내보내고 제한을 해제하기 전까지 다시 가입할 수 없습니다."
      )
      expect(activity_link).to be_present
      expect(management.at_css("[data-member-action='suspend_activity'] form")).to be_nil
      expect(ban_link).to be_present
      expect(management.at_css("[data-member-action='ban_from_group'] form")).to be_nil
      expect(removal_form).to be_present
      expect(removal_form["data-turbo-confirm"]).to eq(I18n.t("group_memberships.management.remove_confirmation", name: member.name))
      expect(removal_form.at_css("[name^='moderation_action']")).to be_nil

      group_admin_membership = group.group_memberships.find_by!(user: group_admin)
      expect(page.at_css("#group_membership_#{group_admin_membership.id} [data-member-management]")).to be_nil

      post group_group_membership_activity_suspensions_path(group, membership), params: {
        moderation_action: { public_reason: "Community rule", internal_note: "Case 10" }
      }

      suspension = membership.current_activity_suspension_action
      expect(membership.reload).to be_activity_suspended
      expect(response).to redirect_to(group_members_path(group))

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      member_card = page.at_css("#group_membership_#{membership.id}")
      history = page.at_css("#membership-operations-history")

      expect(member_card.text).to include("활동 정지", "Community rule")
      expect(history.text).to include(
        "#{group_admin.name}님이 #{member.name}님의 동아리 활동을 정지했습니다.",
        "Community rule",
        "Case 10"
      )
      sign_in group_admin
      post group_group_membership_activity_restorations_path(group, membership), params: {
        expected_action_id: membership.current_activity_suspension_action&.id,
        moderation_action: { public_reason: "Restored", internal_note: "Reviewed" }
      }

      restore = ModerationAction.order(:id).last
      expect(membership.reload).to be_moderation_status_normal
      expect(restore).to have_attributes(action_type: "restore_activity", reversal_of: suspension)
    end

    it "does not let a global admin suspend or restore group membership activity" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Activity boundary", group_type: :private_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      global_admin = User.create!(name: "Global admin", email: "activity-request-global@example.com", password: "password123!", global_admin: true)
      sign_in global_admin

      expect {
        post group_group_membership_activity_suspensions_path(group, membership), params: {
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(ModerationAction, :count)

      membership.update!(moderation_status: :activity_suspended)
      expect {
        post group_group_membership_activity_restorations_path(group, membership), params: {
          expected_action_id: membership.current_activity_suspension_action&.id,
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(ModerationAction, :count)
    end

    it "blocks activity moderation by a non-admin" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Activity guards", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      other = User.create!(name: "Other", email: "activity-request-other@example.com", password: "password123!")
      sign_in other

      expect {
        post group_group_membership_activity_suspensions_path(group, membership), params: {
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(ModerationAction, :count)
      expect(membership.reload).to be_moderation_status_normal
    end

    it "blocks new member moderation after closure but restores an existing activity suspension" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Inactive moderation", group_type: :public_group)
      suspended_membership = group.group_memberships.create!(user: member, status: :active)
      ordinary_user = User.create!(name: "Ordinary member", email: "inactive-moderation-member@example.com", password: "password123!")
      ordinary_membership = group.group_memberships.create!(user: ordinary_user, status: :active)
      GroupMemberships::SuspendActivity.new(
        suspended_membership,
        actor: group_admin,
        public_reason: "Before closure"
      ).call!
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in group_admin

      expect {
        post group_group_membership_activity_suspensions_path(group, ordinary_membership), params: {
          moderation_action: { public_reason: "Blocked" }
        }
        delete remove_group_group_membership_path(group, ordinary_membership)
        post group_group_membership_member_bans_path(group, ordinary_membership), params: {
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(ModerationAction, :count)
      expect(ordinary_membership.reload).to be_persisted
      expect(group.group_member_bans.where(user: ordinary_user)).to be_empty

      post group_group_membership_activity_restorations_path(group, suspended_membership), params: {
        expected_action_id: suspended_membership.current_activity_suspension_action&.id,
        moderation_action: { public_reason: "Restored after closure" }
      }
      expect(suspended_membership.reload).to be_moderation_status_normal
      expect(ModerationAction.where(target: suspended_membership).action_type_restore_activity).to exist
    end

    it "lets the group_admin remove an active ordinary member directly" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Direct removal", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      sign_in group_admin

      expect {
        delete remove_group_group_membership_path(group, membership)
      }.to change(GroupMembership, :count).by(-1)
        .and change(GroupMembershipRemoval, :count).by(1)
      removal = GroupMembershipRemoval.find_by!(group:, user: member)
      expect(removal).to have_attributes(group:, user: member, removed_by: group_admin)
      expect(response).to redirect_to(group_members_path(group))
    end

    it "lets the group_admin remove an activity-suspended member and preserves moderation history" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Suspended removal", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      GroupMemberships::SuspendActivity.new(
        membership,
        actor: group_admin,
        public_reason: "Community rule"
      ).call!
      suspension = membership.current_activity_suspension_action
      sign_in group_admin

      expect {
        delete remove_group_group_membership_path(group, membership)
      }.to change(GroupMembership, :count).by(-1)
        .and change(GroupMembershipRemoval, :count).by(1)
      expect(ModerationAction.find(suspension.id)).to have_attributes(
        target_type: "GroupMembership",
        target_id: membership.id
      )

      sign_in member
      post group_group_memberships_path(group)
      expect(group.group_memberships.find_by!(user: member)).to be_moderation_status_normal
      expect(GroupMembershipRemoval.exists?(group:, user: member)).to be(false)
    end

    it "blocks removal by ordinary members and global admins and removal of the group_admin" do
      other = User.create!(name: "Other manager", email: "other-manager@example.com", password: "password123!", password_confirmation: "password123!")
      global_admin = User.create!(name: "Global admin", email: "remove-global-admin@example.com", password: "password123!", global_admin: true)
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Removal guards", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      group_admin_membership = group.group_memberships.find_by!(user: group_admin)
      sign_in other

      expect {
        delete remove_group_group_membership_path(group, membership)
      }.not_to change(GroupMembership, :count)

      sign_in global_admin
      expect {
        delete remove_group_group_membership_path(group, membership)
      }.not_to change(GroupMembership, :count)

      sign_in group_admin
      expect {
        delete remove_group_group_membership_path(group, group_admin_membership)
      }.not_to change(GroupMembership, :count)
    end

    it "rejects an approval request without preventing a later request" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Reject request", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      sign_in group_admin

      expect {
        delete reject_group_group_membership_path(group, membership)
      }.to change(GroupMembership, :count).by(-1)
      expect(response).to redirect_to(group_members_path(group))

      delete reject_group_group_membership_path(group, membership)
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(group_members_path(group))
      expect(flash[:alert]).to eq(I18n.t("group_memberships.alerts.stale_action"))

      sign_in member
      expect {
        post group_group_memberships_path(group)
      }.to change(GroupMembership, :count).by(1)
      expect(group.group_memberships.find_by!(user: member)).to be_pending
    end

    it "revokes a private invitation and removes it from the invitee's index" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Revoked invitation", group_type: :private_group)
      invitation = group.group_memberships.create!(user: member, status: :invited)
      sign_in group_admin

      expect {
        delete revoke_group_group_membership_path(group, invitation)
      }.to change(GroupMembership, :count).by(-1)
      expect(response).to redirect_to(group_members_path(group))

      sign_in member
      get groups_path
      expect(response.body).not_to include(group.name)
    end

    it "blocks reject and revoke for the wrong actor, state, or group type" do
      approval = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval guards", group_type: :approval_group)
      pending = approval.group_memberships.create!(user: member, status: :pending)
      private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private guards", group_type: :private_group)
      invitation = private_group.group_memberships.create!(user: member, status: :invited)
      other = User.create!(name: "Other actions", email: "other-actions@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in other

      expect {
        delete reject_group_group_membership_path(approval, pending)
        delete revoke_group_group_membership_path(private_group, invitation)
      }.not_to change(GroupMembership, :count)

      sign_in group_admin
      pending.update!(status: :active)
      invitation.update!(status: :active)
      wrong_reject_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public reject", group_type: :public_group)
      wrong_reject = wrong_reject_group.group_memberships.create!(user: member, status: :pending)
      wrong_revoke = approval.group_memberships.create!(user: other, status: :invited)
      expect {
        delete reject_group_group_membership_path(approval, pending)
        delete revoke_group_group_membership_path(private_group, invitation)
        delete reject_group_group_membership_path(wrong_reject_group, wrong_reject)
        delete revoke_group_group_membership_path(approval, wrong_revoke)
      }.not_to change(GroupMembership, :count)
    end

    it "shows approval and invitation management actions to group_admins" do
      approval = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval UI", group_type: :approval_group)
      approval.group_memberships.create!(user: member, status: :pending)
      sign_in group_admin
      get group_members_path(approval)
      expect(response.body).to include("승인", "거절")

      private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Invitation UI", group_type: :private_group)
      private_group.group_memberships.create!(user: member, status: :invited)
      get group_members_path(private_group)
      expect(response.body).to include("보낸 초대", "초대 취소")
    end

    it "keeps invitations read-only when a private group is inactive" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Inactive invitations", group_type: :private_group)
      invitation = group.group_memberships.create!(user: member, status: :invited)
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)

      sign_in group_admin
      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(member.name, "보낸 초대")
      expect(page.at_css(%(form[action="#{revoke_group_group_membership_path(group, invitation)}"]))).to be_nil

      global_admin = User.create!(name: "Global admin", email: "inactive-invitation-admin@example.com", password: "password123!", global_admin: true)
      sign_in global_admin
      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(member.name, "보낸 초대")
      expect(page.at_css(%(form[action="#{revoke_group_group_membership_path(group, invitation)}"]))).to be_nil
    end

    it "blocks invitation acceptance when the group is inactive" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Closed private", group_type: :private_group)
      invitation = group.group_memberships.create!(user: member, status: :invited)
      group.update!(
        lifecycle_status: :inactive,
        closure_reason: "Test closure",
        closed_at: Time.current
      )
      sign_in member
      get groups_path
      expect(response.body).not_to include(group.name)
      patch accept_group_group_membership_path(group, invitation)
      expect(invitation.reload).to be_invited
    end
  end

  describe "membership lifecycle history" do
    it "records public join, approval request, approval, cancellation, and rejection with the correct actors" do
      public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "History public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "History approval", group_type: :approval_group)
      sign_in member

      post group_group_memberships_path(public_group)
      post group_group_memberships_path(approval_group)
      request = approval_group.group_memberships.find_by!(user: member)

      expect(public_group.group_membership_events.recent.first).to have_attributes(event_type: "joined", user: member, actor: member)
      expect(approval_group.group_membership_events.recent.first).to have_attributes(event_type: "requested_to_join", user: member, actor: member)

      delete group_group_membership_path(approval_group, request)
      expect(approval_group.group_membership_events.recent.first).to have_attributes(event_type: "join_request_cancelled", user: member, actor: member)

      post group_group_memberships_path(approval_group)
      request = approval_group.group_memberships.find_by!(user: member)
      sign_in group_admin
      patch group_group_membership_path(approval_group, request)
      expect(approval_group.group_membership_events.recent.first).to have_attributes(event_type: "approved", user: member, actor: group_admin)

      other = User.create!(name: "Rejected", email: "membership-event-rejected@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in other
      post group_group_memberships_path(approval_group)
      rejected_request = approval_group.group_memberships.find_by!(user: other)
      sign_in group_admin
      delete reject_group_group_membership_path(approval_group, rejected_request)
      expect(approval_group.group_membership_events.recent.first).to have_attributes(event_type: "request_rejected", user: other, actor: group_admin)
    end

    it "records private invitation, acceptance, decline, and revocation with the correct actors" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "History private", group_type: :private_group)
      declined_user = User.create!(name: "Declined", email: "membership-event-declined@example.com", password: "password123!", password_confirmation: "password123!")
      revoked_user = User.create!(name: "Revoked", email: "membership-event-revoked@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in group_admin

      post invite_group_group_memberships_path(group), params: { user_id: member.id }
      invitation = group.group_memberships.find_by!(user: member)
      expect(group.group_membership_events.recent.first).to have_attributes(event_type: "invited", user: member, actor: group_admin)

      sign_in member
      patch accept_group_group_membership_path(group, invitation)
      expect(group.group_membership_events.recent.first).to have_attributes(event_type: "invitation_accepted", user: member, actor: member)

      sign_in group_admin
      post invite_group_group_memberships_path(group), params: { user_id: declined_user.id }
      declined_invitation = group.group_memberships.find_by!(user: declined_user)
      sign_in declined_user
      delete decline_group_group_membership_path(group, declined_invitation)
      expect(group.group_membership_events.recent.first).to have_attributes(event_type: "invitation_declined", user: declined_user, actor: declined_user)

      sign_in group_admin
      post invite_group_group_memberships_path(group), params: { user_id: revoked_user.id }
      revoked_invitation = group.group_memberships.find_by!(user: revoked_user)
      delete revoke_group_group_membership_path(group, revoked_invitation)
      expect(group.group_membership_events.recent.first).to have_attributes(event_type: "invitation_revoked", user: revoked_user, actor: group_admin)
    end

    it "preserves left and removed events after membership deletion and keeps removal markers separate" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "History endings", group_type: :public_group)
      leaving_member = group.group_memberships.create!(user: member, status: :active)
      sign_in member

      delete group_group_membership_path(group, leaving_member)
      expect(group.group_membership_events.recent.first).to have_attributes(event_type: "left", user: member, actor: member)
      expect(GroupMembershipRemoval.exists?(group:, user: member)).to be(false)

      sign_in member
      post group_group_memberships_path(group)
      rejoined_membership = group.group_memberships.find_by!(user: member)
      sign_in group_admin
      delete remove_group_group_membership_path(group, rejoined_membership)

      removed_event = group.group_membership_events.recent.first
      expect(removed_event).to have_attributes(event_type: "removed", user: member, actor: group_admin)
      expect(GroupMembershipRemoval.exists?(group:, user: member)).to be(true)

      sign_in member
      post group_group_memberships_path(group)
      expect(GroupMembershipRemoval.exists?(group:, user: member)).to be(false)
      expect(GroupMembershipEvent.exists?(removed_event.id)).to be(true)
    end

    it "does not duplicate activity moderation in membership history" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "History moderation", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      sign_in group_admin
      event_count = GroupMembershipEvent.count

      expect {
        post group_group_membership_activity_suspensions_path(group, membership), params: {
          moderation_action: { public_reason: "Community rule" }
        }
      }.to change(ModerationAction, :count).by(1)
      expect(GroupMembershipEvent.count).to eq(event_count)

      expect {
        post group_group_membership_activity_restorations_path(group, membership), params: {
          expected_action_id: membership.current_activity_suspension_action&.id,
          moderation_action: { public_reason: "Restored" }
        }
      }.to change(ModerationAction, :count).by(1)
      expect(GroupMembershipEvent.count).to eq(event_count)
    end

    it "rolls back removal marker and membership deletion when event creation fails" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "History atomicity", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      sign_in group_admin
      allow(GroupMembershipEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupMembershipEvent.new))

      event_count = GroupMembershipEvent.count

      delete remove_group_group_membership_path(group, membership)

      expect(response).to have_http_status(:unprocessable_content)
      expect(GroupMembership.exists?(membership.id)).to be(true)
      expect(GroupMembershipRemoval.exists?(group:, user: member)).to be(false)
      expect(GroupMembershipEvent.count).to eq(event_count)
    end
  end

  describe "member management history UI" do
    it "combines lifecycle and moderation history after memberships are deleted" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Combined history", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      suspension = GroupMemberships::SuspendActivity.new(
        membership,
        actor: group_admin,
        public_reason: "Public suspension reason",
        internal_note: "Operations note"
      ).call!.current_activity_suspension_action
      GroupMemberships::RestoreActivity.new(
        membership,
        expected_action_id: membership.current_activity_suspension_action&.id,
        actor: group_admin,
        public_reason: "Public restore reason",
        internal_note: "Restore note"
      ).call!
      sign_in group_admin
      delete remove_group_group_membership_path(group, membership)

      leaving_user = User.create!(name: "Leaving member", email: "history-ui-leaving@example.com", password: "password123!", password_confirmation: "password123!")
      leaving_membership = group.group_memberships.create!(user: leaving_user, status: :active)
      sign_in leaving_user
      delete group_group_membership_path(group, leaving_membership)

      group_admin.update_column(:global_admin, true)
      sign_in group_admin
      get group_members_path(group)
      history = Nokogiri::HTML(response.body).at_css("#membership-operations-history")

      expect(history.text).to include(
        "#{group_admin.name}님이 #{member.name}님을 동아리에서 내보냈습니다.",
        "#{group_admin.name}님이 #{member.name}님의 동아리 활동을 정지했습니다.",
        "#{group_admin.name}님이 #{member.name}님의 동아리 활동 정지를 해제했습니다.",
        "#{leaving_user.name}님이 동아리에서 탈퇴했습니다.",
        "Public suspension reason",
        "Public restore reason",
        "Operations note",
        "Restore note"
      )
      expect(history.text).not_to include("suspend_activity", "restore_activity", "removed", "left")
      expect(history.css("[data-role-badge]").map(&:text)).to eq([ "동아리 관리자" ] * 3)
      leaving_entry = history.css("article").find { |entry| entry.text.include?("#{leaving_user.name}님이 동아리에서 탈퇴했습니다.") }
      expect(leaving_entry.at_css("[data-role-badge]")).to be_nil
      expect(ModerationAction.for_membership_group(group)).to include(suspension)
    end

    it "orders both sources newest first and deterministically when timestamps match" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ordered history", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      timestamp = Time.zone.parse("2026-08-30 15:22:00")
      lifecycle = group.group_membership_events.create!(
        user: member,
        actor: member,
        event_type: :joined,
        created_at: timestamp
      )
      moderation = ModerationAction.create!(
        target: membership,
        actor: group_admin,
        action_type: :suspend_activity,
        public_reason: "Same timestamp",
        created_at: timestamp
      )
      newer = group.group_membership_events.create!(
        user: member,
        actor: member,
        event_type: :left,
        created_at: timestamp + 1.second
      )
      sign_in group_admin

      get group_members_path(group)
      history_text = Nokogiri::HTML(response.body).at_css("#membership-operations-history").text
      newer_position = history_text.index("#{member.name}님이 동아리에서 탈퇴했습니다")
      moderation_position = history_text.index("#{group_admin.name}님이 #{member.name}님의 동아리 활동을 정지했습니다")
      lifecycle_position = history_text.index("#{member.name}님이 동아리에 가입했습니다")

      expect(newer).to be_present
      expect(moderation).to be_present
      expect(lifecycle).to be_present
      expect(newer_position).to be < moderation_position
      expect(moderation_position).to be < lifecycle_position
    end

    it "keeps current suspension state and reason without inline history details" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Current suspension", group_type: :public_group)
      membership = group.group_memberships.create!(user: member, status: :active)
      GroupMemberships::SuspendActivity.new(
        membership,
        actor: group_admin,
        public_reason: "Current public reason",
        internal_note: "Current internal note"
      ).call!
      sign_in group_admin

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      current_members = page.at_css("#current-members")
      management = page.at_css("#group_membership_#{membership.id} [data-member-management]")
      history = page.at_css("#membership-operations-history")

      expect(current_members.text).to include(member.name, "활동 정지", "Current public reason", "활동 복구")
      expect(management.css("[data-member-action]").map { |action| action["data-member-action"] }).to eq(
        %w[restore_activity remove ban_from_group]
      )
      expect(management.text).to include("활동 복구", "내보내기", "동아리 이용 제한")
      expect(management.css("details, summary")).to be_empty
      restore_link = management.at_css("a[href='#{new_group_group_membership_activity_restoration_path(group, membership)}']")
      ban_link = management.at_css("a[href='#{new_group_group_membership_member_ban_path(group, membership)}']")
      expect(restore_link).to be_present
      expect(management.at_css("[data-member-action='restore_activity'] form")).to be_nil
      expect(ban_link).to be_present
      expect(management.at_css("[data-member-action='ban_from_group'] form")).to be_nil
      expect(current_members.text).not_to include(
        I18n.t("group_memberships.moderation.history.title")
      )
      expect(history.text).to include("Current public reason", "Current internal note")
    end
  end

  describe "group member bans" do
    def ban_membership(group, membership, reason: "Rule violation")
      sign_in group.group_admin
      post group_group_membership_member_bans_path(group, membership), params: {
        moderation_action: { public_reason: reason, internal_note: "Operations only" }
      }
      group.group_member_bans.find_by!(user: membership.user)
    end

    it "shows only approval actions for a pending request and rejects a direct ban" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Pending review", group_type: :approval_group)
      membership = group.group_memberships.create!(user: member, status: :pending)
      sign_in group_admin

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(form[action="#{group_group_membership_path(group, membership)}"]))).to be_present
      expect(page.at_css(%(form[action="#{reject_group_group_membership_path(group, membership)}"]))).to be_present
      expect(page.at_css("a[href='#{new_group_group_membership_member_ban_path(group, membership)}']")).to be_nil

      expect {
        post group_group_membership_member_bans_path(group, membership), params: {
          moderation_action: { public_reason: "Not active" }
        }
      }.not_to change(GroupMemberBan, :count)
      expect(response).to redirect_to(root_path)
      expect(membership.reload).to be_pending
    end

    it "blocks public joins, approval requests and approvals, and private invitations and acceptance" do
      public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ban public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ban approval", group_type: :approval_group)
      private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ban private", group_type: :private_group)

      public_ban = ban_membership(public_group, public_group.group_memberships.create!(user: member, status: :active))
      approval_ban = ban_membership(approval_group, approval_group.group_memberships.create!(user: member, status: :active))
      private_ban = ban_membership(private_group, private_group.group_memberships.create!(user: member, status: :active))
      expect([ public_ban, approval_ban, private_ban ]).to all(be_persisted)

      sign_in member
      expect { post group_group_memberships_path(public_group) }.not_to change(GroupMembership, :count)
      expect { post group_group_memberships_path(approval_group) }.not_to change(GroupMembership, :count)

      sign_in group_admin
      expect {
        post invite_group_group_memberships_path(private_group), params: { user_id: member.id }
      }.not_to change(GroupMembership, :count)

      GroupMembership.insert!({
        group_id: approval_group.id,
        user_id: member.id,
        status: GroupMembership.statuses.fetch("pending"),
        moderation_status: GroupMembership.moderation_statuses.fetch("normal"),
        created_at: Time.current,
        updated_at: Time.current
      })
      pending_id = approval_group.group_memberships.find_by!(user: member).id
      patch group_group_membership_path(approval_group, pending_id)
      expect(GroupMembership.find(pending_id)).to be_pending

      GroupMembership.insert!({
        group_id: private_group.id,
        user_id: member.id,
        status: GroupMembership.statuses.fetch("invited"),
        moderation_status: GroupMembership.moderation_statuses.fetch("normal"),
        created_at: Time.current,
        updated_at: Time.current
      })
      invitation_id = private_group.group_memberships.find_by!(user: member).id
      sign_in member
      patch accept_group_group_membership_path(private_group, invitation_id)
      expect(GroupMembership.find(invitation_id)).to be_invited
    end

    it "shows sent invitation management without the old invitation select" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ban candidates", group_type: :private_group)
      invitee = User.create!(name: "Invitee", email: "sent-invitee@example.com", password: "password123!")
      invitation = group.group_memberships.create!(user: invitee, status: :invited)
      sign_in group_admin

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(form[action="#{invite_group_group_memberships_path(group)}"]))).to be_nil
      expect(page.text).to include(I18n.t("groups.invitations.sent_title"), invitee.name)
      expect(page.at_css(%(form[action="#{revoke_group_group_membership_path(group, invitation)}"]))).to be_present
    end

    it "unbans without restoring membership and permits each normal participation flow again" do
      public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Unban public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Unban approval", group_type: :approval_group)
      private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Unban private", group_type: :private_group)
      bans = [
        ban_membership(public_group, public_group.group_memberships.create!(user: member, status: :active)),
        ban_membership(approval_group, approval_group.group_memberships.create!(user: member, status: :active)),
        ban_membership(private_group, private_group.group_memberships.create!(user: member, status: :active))
      ]

      bans.each do |ban|
        post group_group_member_ban_restorations_path(ban.group, ban), params: {
          moderation_action: { public_reason: "Restriction lifted" }
        }
      end
      expect(GroupMemberBan.where(id: bans.map(&:id))).to be_empty
      expect(GroupMembership.where(user: member, group: [ public_group, approval_group, private_group ])).to be_empty

      get group_members_path(public_group)
      history = Nokogiri::HTML(response.body).at_css("#membership-operations-history").text
      expect(history).to include(
        "#{group_admin.name}님이 #{member.name}님의 동아리 이용을 제한했습니다.",
        "#{group_admin.name}님이 #{member.name}님의 동아리 이용 제한을 해제했습니다.",
        "Restriction lifted"
      )

      sign_in member
      post group_group_memberships_path(public_group)
      post group_group_memberships_path(approval_group)
      expect(public_group.group_memberships.find_by!(user: member)).to be_active
      expect(approval_group.group_memberships.find_by!(user: member)).to be_pending

      sign_in group_admin
      post invite_group_group_memberships_path(private_group), params: { user_id: member.id }
      expect(private_group.group_memberships.find_by!(user: member)).to be_invited
    end

    it "unbans an existing restriction after the group closes" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Inactive unban", group_type: :public_group)
      ban = ban_membership(group, group.group_memberships.create!(user: member, status: :active))
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in group_admin

      expect {
        post group_group_member_ban_restorations_path(group, ban), params: {
          moderation_action: { public_reason: "Lifted after closure" }
        }
      }.to change(GroupMemberBan, :count).by(-1)
      expect(ModerationAction.action_type_unban_from_group.where(reversal_of: ban.current_ban_action)).to exist
    end

    it "shows current restrictions and ban history to global admins without mutation forms" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ban inspection", group_type: :public_group)
      ban = ban_membership(group, group.group_memberships.create!(user: member, status: :active), reason: "Visible reason")
      other = User.create!(name: "Other member", email: "ban-global-other@example.com", password: "password123!")
      other_membership = group.group_memberships.create!(user: other, status: :active)
      global_admin = User.create!(name: "Global admin", email: "ban-global@example.com", password: "password123!", global_admin: true)
      sign_in global_admin

      get group_members_path(group)
      page = Nokogiri::HTML(response.body)
      history = page.at_css("#membership-operations-history")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(member.name, "Visible reason", "Operations only")
      expect(history.text).to include("#{group_admin.name}님이 #{member.name}님의 동아리 이용을 제한했습니다.")
      expect(page.at_css("a[href='#{new_group_group_member_ban_restoration_path(group, ban)}']")).to be_nil
      expect(page.at_css("a[href='#{new_group_group_membership_member_ban_path(group, other_membership)}']")).to be_nil

      expect {
        post group_group_membership_member_bans_path(group, other_membership), params: {
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(GroupMemberBan, :count)

      expect {
        post group_group_member_ban_restorations_path(group, ban), params: {
          moderation_action: { public_reason: "Blocked" }
        }
      }.not_to change(GroupMemberBan, :count)
    end
  end
end
