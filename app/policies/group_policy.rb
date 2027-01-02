class GroupPolicy < ApplicationPolicy
  class AdminInventoryScope < Scope
    def resolve
      user&.global_admin? ? scope.all : scope.none
    end
  end

  class MembershipScope < Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      membership_group_ids = GroupMembership.active.where(user: user).select(:group_id)
      scope.where(id: membership_group_ids, lifecycle_status: %i[pending_approval active inactive])
    end
  end

  class CreateJjaekScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      writable_group_ids = GroupMembership.active.moderation_status_normal.where(user: user).select(:group_id)
      banned_group_ids = GroupMemberBan.where(user:).select(:group_id)
      scope.active.where(operation_suspended_at: nil, id: writable_group_ids).where.not(id: banned_group_ids)
    end
  end

  class PastMembershipScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      event_group_ids = GroupMembershipEvent.participations.where(user:).select(:group_id)
      banned_group_ids = GroupMembershipEvent.ban_history_for(user).select(:membership_group_id)
      current_group_ids = GroupMembership.active.where(user:).select(:group_id)
      scope.where(id: event_group_ids).or(scope.where(id: banned_group_ids)).where.not(id: current_group_ids)
    end
  end

  class CleanupContentScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      past_groups = PastMembershipScope.new(user, scope).resolve
      banned_group_ids = GroupMemberBan.where(user:).select(:group_id)
      readable_group_ids = PublicOrMemberContentScope.new(user, Group).resolve.select(:id)
      past_groups.or(scope.where(id: banned_group_ids)).where.not(id: readable_group_ids)
    end
  end

  def cleanup_content?
    CleanupContentScope.new(user, Group).resolve.exists?(record.id)
  end

  def hide_from_list?
    return false unless manage_membership_order?
    membership = record.group_memberships.active.find_by(user:)
    return PastMembershipScope.new(user, Group).resolve.exists?(record.id) unless membership

    membership.removable_from_list?
  end

  class PublicOrMemberContentScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      open_public_groups = scope.active.public_group.where(operation_suspended_at: nil)
      return open_public_groups if user.global_admin?

      membership_group_ids = GroupMembership.active.where(user:).select(:group_id)
      member_groups = scope.where(id: membership_group_ids)
      banned_group_ids = GroupMemberBan.where(user:).select(:group_id)

      open_public_groups
        .or(member_groups.where(lifecycle_status: %i[active inactive]))
        .or(member_groups.pending_approval.where.not(closed_at: nil))
        .where.not(id: banned_group_ids)
    end
  end

  class ReadableContentScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?
      return scope.where.not(lifecycle_status: %i[rejected cancelled]) if user.global_admin?

      PublicOrMemberContentScope.new(user, scope).resolve
    end
  end

  class AnnouncementScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      banned_group_ids = GroupMemberBan.where(user:).select(:group_id)
      public_groups = scope.active.public_group
      return public_groups.where.not(id: banned_group_ids) if user.global_admin?

      membership_group_ids = GroupMembership.active.where(user:).select(:group_id)
      public_groups.or(scope.where(lifecycle_status: %i[active inactive], id: membership_group_ids))
        .where.not(id: banned_group_ids)
    end
  end

  def read_announcements?
    AnnouncementScope.new(user, Group).resolve.exists?(record.id)
  end

  def manage_announcements?
    record.active? && update?
  end

  def index?
    user.present?
  end

  def manage_membership_order?
    user.present? && !user.global_admin?
  end

  def show?
    return false unless user.present?
    return true if operational_investigator?
    return record.group_admin?(user) if record.application_ended?
    return record.group_admin?(user) if record.pending_opening_application?
    return record.group_admin?(user) || member_with_basic_access? if record.pending_reactivation_request?
    return member_with_basic_access? if record.inactive?
    return true unless record.private_group?

    member_with_basic_access?
  end

  def create?
    user.present? && user.active_account? && record.group_admin?(user) && record.group_type.in?(Group::USER_CREATABLE_TYPES)
  end

  def view_images?
    show? || cleanup_content?
  end

  def update?
    user.present? && record.operation_active? && record.group_admin?(user)
  end

  alias_method :edit?, :update?

  def read_jjaeks?
    return false unless user.present? && !record.application_ended?

    operational_investigator? || read_public_or_member_jjaeks?
  end

  def read_content_as_group_admin?
    record.group_admin?(user) && read_jjaeks?
  end

  def read_public_or_member_jjaeks?
    record.persisted? && PublicOrMemberContentScope.new(user, Group).resolve.exists?(record.id)
  end

  def create_jjaek?
    record.activity_allowed_for?(user)
  end

  def view_members?
    return false unless user.present?
    return true if operational_investigator?

    !record.application_ended? && record.group_admin?(user)
  end

  def manage?
    record.group_admin?(user) && view_members?
  end

  def view_content_inventory?
    user.present? && record.group_admin?(user) && (record.active? || record.inactive?)
  end

  def close?
    user.present? && record.operation_active? && record.active? && record.group_admin?(user)
  end

  def request_reactivation?
    user.present? && record.operation_active? && record.inactive? && record.group_admin?(user)
  end

  def transfer_admin?
    user.present? && operational_investigator? && record.operation_active? && (record.active? || record.inactive?)
  end

  def request_admin_transfer?
    record.can_request_admin_transfer?(user)
  end

  def suspend_operation?
    user.present? && user.global_admin? && record.active? && record.operation_active?
  end

  def restore_operation?
    user.present? && user.global_admin? && record.operation_suspended?
  end

  def manage_approvals?
    user.present? && user.global_admin?
  end

  def approve?
    manage_approvals? && record.pending_approval?
  end

  def reject?
    manage_approvals? && (record.pending_opening_application? || record.pending_reactivation_request?)
  end

  def cancel_application?
    user.present? && record.group_admin?(user) && record.pending_opening_application?
  end

  def withdraw_reactivation?
    user.present? && record.group_admin?(user) && record.pending_reactivation_request?
  end

  def view_admin_details?
    user.present? && user.global_admin?
  end

  alias_method :view_admin_inventory?, :view_admin_details?

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?
      return scope.all if user.global_admin?

      accessible_group_ids = GroupMembership.active.where(user: user).select(:group_id)
      active_discoverable = scope.active.where(group_type: %i[public_group approval_group])
      current_memberships = scope.where(id: accessible_group_ids)
      administered_applications = scope.where(lifecycle_status: %i[pending_approval rejected cancelled], group_admin: user)

      active_discoverable
        .or(current_memberships.where(lifecycle_status: %i[active inactive]))
        .or(current_memberships.pending_approval.where.not(closed_at: nil))
        .or(administered_applications)
        .distinct
    end
  end

  class NameSearchScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      visible_group_ids = Scope.new(user, scope).resolve.reselect(:id)
      scope.where(id: visible_group_ids).or(scope.active)
    end
  end

  private

  def operational_investigator?
    user.global_admin?
  end

  def member_with_basic_access?
    record.active_member?(user)
  end
end
