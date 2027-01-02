class GroupMembershipsController < ApplicationController
  before_action :set_group, except: %i[accept decline]
  before_action :prepare_join_request, only: :create
  before_action :prepare_invitation, only: :invite
  before_action :authorize_group_access, only: %i[update destroy reject revoke remove]
  before_action :set_membership, only: :destroy
  before_action :set_membership_for_management_action, only: %i[update reject revoke remove]
  before_action :set_own_invitation, only: %i[accept decline]
  rate_limit to: 15, within: 1.hour, by: -> { current_user.id }, name: "join",
             with: :join_rate_limit_exceeded, only: :create
  rate_limit to: 30, within: 1.hour, by: -> { current_user.id }, name: "invite",
             with: :invitation_rate_limit_exceeded, only: :invite

  def create
    saved = with_active_user_lock do
      @group.with_lock do
        authorize @membership
        next false unless @membership.save

        event = record_membership_event!(@membership.active? ? :joined : :requested_to_join)
        if event.requested_to_join?
          Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ @group.group_admin_id ])
        end
        true
      end
    end

    if saved
      notice = @membership.active? ? t("group_memberships.notices.joined") : t("group_memberships.notices.requested")
      redirect_to @group, notice: notice
    else
      redirect_to @group, alert: @membership.errors.full_messages.to_sentence
    end
  end

  def update
    authorize @membership, :approve?, policy_class: GroupMembershipPolicy
    @group.with_lock do
      set_membership_for_management_action
      return if performed?

      authorize @membership, :approve?
      @membership.active!
      event = record_membership_event!(:approved)
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ event.user_id ])
      event
    end

    redirect_to group_members_path(@group), notice: t("group_memberships.notices.approved"), status: :see_other
  end

  def invite
    saved = with_relationship_user_locks(@membership.user) do
      @group.with_lock do
        authorize @membership, :invite?
        next false unless @membership.save

        event = record_membership_event!(:invited)
        Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ event.user_id ])
        true
      end
    end

    if saved
      redirect_to invitation_return_path, notice: t("group_memberships.notices.invited")
    else
      redirect_to invitation_return_path, alert: @membership.errors.full_messages.to_sentence
    end
  rescue Pundit::NotAuthorizedError
    raise unless profile_invitation_return?

    redirect_to invitation_return_path, alert: t("auth.alerts.not_authorized")
  end

  def accept
    authorize @membership, :accept?, policy_class: GroupMembershipPolicy
    @membership.group.with_lock do
      set_own_invitation
      return if performed?

      authorize @membership, :accept?
      @membership.active!
      event = record_membership_event!(:invitation_accepted)
      admin_id = event.group.group_admin_id
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ admin_id ])
    end

    redirect_to @membership.group, notice: t("group_memberships.notices.accepted")
  end

  def decline
    authorize @membership, :decline?, policy_class: GroupMembershipPolicy
    @membership.group.with_lock do
      set_own_invitation
      return if performed?

      authorize @membership, :decline?
      event = record_membership_event!(:invitation_declined)
      admin_id = event.group.group_admin_id
      @membership.destroy!
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ admin_id ])
    end

    redirect_to groups_path, notice: t("group_memberships.notices.declined"), status: :see_other
  end

  def reject
    authorize @membership, :reject?, policy_class: GroupMembershipPolicy
    @group.with_lock do
      set_membership_for_management_action
      return if performed?

      authorize @membership, :reject?
      event = record_membership_event!(:request_rejected)
      @membership.destroy!
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ event.user_id ])
    end

    redirect_to group_members_path(@group), notice: t("group_memberships.notices.rejected"), status: :see_other
  end

  def revoke
    authorize @membership, :revoke?, policy_class: GroupMembershipPolicy
    return_path = invitation_return_path
    @group.with_lock do
      set_membership_for_management_action
      return if performed?

      authorize @membership, :revoke?
      event = record_membership_event!(:invitation_revoked)
      @membership.destroy!
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ event.user_id ])
    end

    redirect_to return_path, notice: t("group_memberships.notices.revoked"), status: :see_other
  end

  def remove
    authorize @membership, :remove?, policy_class: GroupMembershipPolicy
    @group.with_lock do
      set_membership_for_management_action
      return if performed?

      authorize @membership, :remove?
      event = record_membership_event!(:removed)
      removal = GroupMembershipRemoval.find_or_initialize_by(group: @group, user: @membership.user)
      removal.removed_by = current_user
      removal.save!
      @membership.destroy!
      @group.admin_transfer_requests.where(target_id: event.user_id)
        .cancel_pending!(reason: :target_membership_removed, actor: current_user, authority: :group_admin)
      Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ event.user_id ])
    end

    redirect_to group_members_path(@group), notice: t("group_memberships.notices.removed"), status: :see_other
  end

  def destroy
    authorize @membership, :destroy?, policy_class: GroupMembershipPolicy
    pending = @group.with_lock do
      set_membership
      return if performed?

      authorize @membership
      pending = @membership.pending?
      event = record_membership_event!(pending ? :join_request_cancelled : :left)
      admin_id = event.group.group_admin_id if pending
      @membership.destroy!
      if pending
        Notifications::GroupMembershipNotifier.schedule(event:, recipient_ids: [ admin_id ])
      else
        @group.admin_transfer_requests.where(target_id: event.user_id)
          .cancel_pending!(reason: :target_membership_left, actor: current_user, authority: :member)
      end
      pending
    end

    redirect_to groups_path,
                notice: t(pending ? "group_memberships.notices.cancelled" : "group_memberships.notices.left"),
                status: :see_other
  end

  private

  def prepare_join_request
    @membership = @group.group_memberships.build(
      user: current_user,
      status: @group.public_group? ? :active : :pending
    )
    authorize @membership
  end

  def prepare_invitation
    @membership = @group.group_memberships.build(user_id: params[:user_id], status: :invited)
    authorize @membership, :invite?
  rescue Pundit::NotAuthorizedError
    raise unless profile_invitation_return?

    redirect_to invitation_return_path, alert: t("auth.alerts.not_authorized")
  end

  def join_rate_limit_exceeded
    render_membership_rate_limit(t("group_memberships.alerts.join_rate_limited"))
  end

  def invitation_rate_limit_exceeded
    render_membership_rate_limit(t("group_memberships.alerts.invite_rate_limited"))
  end

  def render_membership_rate_limit(message)
    respond_to do |format|
      format.turbo_stream { render_content_rate_limit_flash(message) }
      format.html { render html: helpers.tag.p(message), layout: true, status: :too_many_requests }
    end
  end

  def profile_invitation_return?
    params[:return_context] == "profile" && @membership&.user.present?
  end

  def invitation_return_path
    profile_invitation_return? ? user_path(@membership.user) : group_members_path(@group)
  end

  def set_group
    @group = policy_scope(Group).find(params[:group_id])
  end

  def set_membership
    @membership = @group.group_memberships.find_by(id: params[:id])
    return if @membership

    redirect_to groups_path, alert: t("group_memberships.alerts.stale_action"), status: :see_other
  end

  def set_membership_for_management_action
    @membership = @group.group_memberships.find_by(id: params[:id])
    return if @membership

    redirect_to group_members_path(@group), alert: t("group_memberships.alerts.stale_action"), status: :see_other
  end

  def set_own_invitation
    @membership = current_user.group_memberships.find_by(id: params[:id], group_id: params[:group_id])
    return if @membership

    redirect_to groups_path, alert: t("group_memberships.alerts.stale_invitation"), status: :see_other
  end

  def authorize_group_access
    authorize @group, :show?
  end

  def record_membership_event!(event_type)
    GroupMembershipEvent.create!(
      group: @membership.group,
      user: @membership.user,
      actor: current_user,
      event_type:
    )
  end
end
