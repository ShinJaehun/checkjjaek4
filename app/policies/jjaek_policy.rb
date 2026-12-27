class JjaekPolicy < ApplicationPolicy
  class AdminInventoryScope < Scope
    def resolve
      user&.global_admin? ? scope.all : scope.none
    end
  end

  class GroupCleanupScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      readable_group_ids = GroupPolicy::ReadableContentScope.new(user, Group).resolve.select(:id)
      past_group_ids = GroupPolicy::PastMembershipScope.new(user, Group).resolve.select(:id)
      scope.where(user_id: user.id, deleted_at: nil, group_id: past_group_ids)
        .where.not(group_id: readable_group_ids)
    end
  end

  def view_admin_inventory?
    user.present? && user.global_admin? && record.user_id != user.id
  end

  def view_hidden_content?
    return false unless user.present? && record.hidden?
    return true if record.user_id == user.id && context_visible_to_user?
    return true if view_admin_inventory?

    group_admin_can_read_hidden_content?
  end

  def view_original_content?
    !record.hidden? || view_hidden_content?
  end

  def view_deleted_tombstone?
    return false unless user.present? && record.hidden? && record.deleted? && context_visible_to_user?

    view_hidden_content? || quoted_jjaek_visible_to_user?
  end

  def view_group_hidden_placeholder?
    return false unless user.present? && record.hidden?
    return false if view_hidden_content?
    return false unless record.current_hide_action&.group_authority?
    return false unless record.group.present?

    context_visible_to_user? && quoted_jjaek_visible_to_user?
  end

  def view_hidden_placeholder?
    return false unless user.present? && record.hidden?
    return false if view_hidden_content?
    return view_group_hidden_placeholder? if record.current_hide_action&.group_authority?
    return false unless record.current_hide_action&.platform_authority?

    context_visible_to_user? && quoted_jjaek_visible_to_user?
  end

  def view_hidden_read_actions?
    return false unless user.present? && record.hidden?

    view_hidden_content? || view_hidden_placeholder?
  end

  def view_group_moderation_history?
    return false unless user.present? && !user.global_admin?
    return false unless record.group.present? && record.group.group_admin?(user)
    return false if record.user_id == user.id

    GroupPolicy.new(user, record.group).read_jjaeks?
  end

  def show?
    return view_hidden_content? || view_deleted_tombstone? || view_hidden_placeholder? if record.hidden?
    return true if user&.global_admin?

    visible_content?
  end

  def visible_for_interaction?
    user.present? && !user.global_admin? && visible_content?
  end

  def visible_content?
    user.present? && !record.hidden? && context_visible_to_user? && quoted_jjaek_visible_to_user?
  end

  def cleanup_profile_reactions?
    return false unless user.present? && !user.global_admin? && record.profile_conversation? && !show?

    record.comments.exists?(user_id: user.id) || record.likes.exists?(user_id: user.id)
  end

  def view_quoted_source?
    source = record.quoted_jjaek
    source.present? && !source.deleted? && self.class.new(user, source).visible_content?
  end

  def view_photos?
    user&.active_account? && !user.suspended? && !record.deleted? && show? && view_original_content?
  end

  def create?
    user.present? && !user.global_admin? &&
      record.user_id == user.id &&
      group_context_allowed? &&
      book_context_allowed? &&
      quoted_context_allowed? &&
      target_user_context_allowed?
  end

  def requote?
    visible_for_interaction? && !record.profile_conversation? && !record.deleted? && requote_source_context_allowed? && !record.private_jjaek? && !record.requote?
  end

  def view_requotes?
    visible_content? && !record.deleted? && !record.requote?
  end

  def view_restricted_requote_details?(requote)
    return false unless view_requotes? && record.user_id == user.id
    return false unless requote.quoted_jjaek_id == record.id && !requote.hidden? && !requote.deleted?

    group = requote.group
    group&.active? && group.approval_group? && GroupPolicy.new(user, group).show? &&
      UserPolicy.new(user, requote.user).show?
  end

  def create_requote?(already_requoted: nil)
    return false unless requote?

    already_requoted.nil? ? !already_requoted? : !already_requoted
  end

  def self.group_share_destinations_for(user, records)
    destinations = records.to_h { |record| [ record.id, [] ] }
    sources = records.select { |record| new(user, record).group_share_source? }.uniq(&:id)
    return destinations if sources.empty?

    groups = GroupPolicy::CreateJjaekScope.new(user, Group).resolve.to_a.sort_by(&:name)
    return destinations if groups.empty?

    shared_groups_by_source = Jjaek.where(user_id: user.id, quoted_jjaek_id: sources.map(&:id), group_id: groups.map(&:id))
      .pluck(:quoted_jjaek_id, :group_id)
      .group_by(&:first)
      .transform_values { |pairs| pairs.map(&:last).to_set }

    sources.each do |source|
      shared_group_ids = shared_groups_by_source.fetch(source.id, Set.new)
      destinations[source.id] = groups.reject { |group| shared_group_ids.include?(group.id) }
    end
    destinations
  end

  def group_share_source?
    user.present? && record.persisted? && record.group_id.blank? &&
      !record.profile_conversation? && record.public_jjaek? && !record.deleted? && !record.requote? && visible_for_interaction?
  end

  def group_share_destinations
    self.class.group_share_destinations_for(user, [ record ]).fetch(record.id)
  end

  def share_to_group?
    group_share_destinations.any?
  end

  def quote_in_group?
    return false unless user.present? && record.persisted? && record.group_id.present?
    return false if record.deleted? || record.requote? || !visible_for_interaction?

    self.class.new(user, Jjaek.new(user:, group: record.group, quoted_jjaek: record)).create?
  end

  def update?
    return false unless user.present? && !user.global_admin? && record.user_id == user.id && !record.deleted? && !record.hidden?
    return true if record.group_id.blank?

    record.group.active? && record.group.activity_allowed_for?(user)
  end

  def destroy?
    user.present? && !user.global_admin? && record.user_id == user.id && !record.deleted?
  end

  def hide?
    user&.global_admin? && record.user_id != user.id && !record.user.global_admin? && !record.deleted? && !record.hidden?
  end

  def restore?
    user&.global_admin? && record.user_id != user.id && !record.user.global_admin? && !record.deleted? && record.hidden? &&
      record.current_hide_action.present?
  end

  def hide_as_group_admin?
    group_admin_moderation_context? &&
      record.group.active? &&
      !record.user.global_admin? &&
      !record.deleted? &&
      !record.hidden?
  end

  def restore_as_group_admin?
    group_admin_moderation_context? &&
      (record.group.active? || record.group.inactive?) &&
      !record.deleted? &&
      record.hidden? &&
      record.current_hide_action.present? &&
      record.current_hide_action.group_authority?
  end

  class MembershipAwareScope < ApplicationPolicy::Scope
    private

    def current_hidden_records(authority:)
      scope.where.not(hidden_at: nil).where(id: current_hidden_target_ids(authority:))
    end

    def current_hidden_target_ids(authority:)
      restored_hide_ids = ModerationAction.action_type_restore.where.not(reversal_of_id: nil).select(:reversal_of_id)

      ModerationAction.action_type_hide
        .where(target_type: "Jjaek", moderation_authority: authority)
        .where.not(id: restored_hide_ids)
        .select(:target_id)
    end

    def readable_member_group_ids
      return Group.none.select(:id) if user.global_admin?

      GroupMembership.active
        .joins(:group)
        .where(user: user, groups: { lifecycle_status: %i[active inactive] })
        .select(:group_id)
    end

    def readable_administered_group_ids
      return Group.none.select(:id) if user.global_admin?

      Group.where(group_admin: user, lifecycle_status: %i[active inactive]).select(:id)
    end
  end

  class Scope < MembershipAwareScope
    def resolve
      return scope.none unless user.present?

      eligible_records = visible_records(scope)
      visible_records = eligible_records.where(hidden_at: nil)
      platform_hidden_records = eligible_records
        .where.not(hidden_at: nil)
        .where(id: current_hidden_target_ids(authority: "platform"))
      records = visible_records.or(platform_hidden_records)

      with_visible_quoted_jjaeks(records, scope.visible)
    end

    private

    def visible_records(visible_scope)
      friend_ids = BookFriendship.connected_ids_for(user)
      ordinary_records = visible_scope.where(group_id: nil).without_profile_conversations
      personal_records = visible_scope.where(group_id: nil)
        .where(user_id: user.id)
        .or(visible_scope.where(group_id: nil, target_user_id: user.id))
        .or(ordinary_records.where(visibility: Jjaek.visibilities[:public_jjaek]))
        .or(ordinary_records.where(user_id: friend_ids, visibility: Jjaek.visibilities[:book_friends]))

      public_group_ids = Group.active.public_group.select(:id)
      group_records = visible_scope.where(group_id: public_group_ids)
        .or(visible_scope.where(group_id: readable_member_group_ids))

      personal_records.or(group_records)
    end

    def with_visible_quoted_jjaeks(records, visible_scope)
      visible_quoted_jjaek_ids = visible_records(visible_scope).where(deleted_at: nil).select(:id)
      deleted_source_requotes = records.where(quoted_jjaek_id: nil).where.not(quoted_source_deleted_at: nil)
      personal_deleted_requotes = deleted_source_requotes.where(group_id: nil, user_id: user.id)
      group_deleted_requotes = deleted_source_requotes.where.not(group_id: nil)

      records
        .where(quoted_jjaek_id: nil, quoted_source_deleted_at: nil)
        .or(records.where(quoted_jjaek_id: visible_quoted_jjaek_ids))
        .or(personal_deleted_requotes)
        .or(group_deleted_requotes)
    end
  end

  class SearchScope < Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      super.where(hidden_at: nil, deleted_at: nil).where.not(user_id: User.where(global_admin: true).select(:id))
    end
  end

  class MyContentHistoryScope < Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      readable = visible_records(scope)
      hidden = readable.where.not(hidden_at: nil)
      readable_posts = readable.where(hidden_at: nil)
        .or(hidden.where(user_id: user.id))
        .or(hidden.where.not(deleted_at: nil))
        .or(hidden.where(id: current_hidden_target_ids(authority: "platform")))
        .or(hidden.where.not(group_id: nil).where(id: current_hidden_target_ids(authority: "group")))

      with_visible_quoted_jjaeks(readable_posts, Jjaek.visible)
    end
  end

  class BookScope < Scope
    def resolve
      return scope.none unless user.present?

      super.where(group_id: nil, quoted_jjaek_id: nil)
    end
  end

  class RestrictedRequoteScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      readable_ids = JjaekPolicy::Scope.new(user, Jjaek.all).resolve.select(:id)
      scope.joins(:group)
        .where(quoted_jjaek_id: Jjaek.where(user_id: user.id).select(:id))
        .where(groups: { lifecycle_status: %i[active inactive] }, hidden_at: nil, deleted_at: nil)
        .where.not(id: readable_ids)
    end
  end

  class GroupContentScope < Scope
    def resolve
      return scope.none unless user.present?
      return scope.all if user.global_admin?

      visible_records = scope.where(
        id: JjaekPolicy::Scope.new(user, Jjaek.all).resolve.select(:id)
      )
      hidden_scope = scope.where(user_id: user.id).where.not(hidden_at: nil)
      public_group_ids = Group.active.public_group.select(:id)
      hidden_own_records = hidden_scope.where(group_id: public_group_ids)
        .or(hidden_scope.where(group_id: readable_member_group_ids))

      hidden_administered_records = scope.where(group_id: readable_administered_group_ids).where.not(hidden_at: nil)
      group_hidden_records = readable_group_hidden_records

      visible_records.or(hidden_own_records).or(hidden_administered_records).or(group_hidden_records)
    end

    private

    def readable_group_hidden_records
      hidden_records = current_hidden_records(authority: "group")

      public_group_ids = Group.active.public_group.select(:id)
      readable_records = hidden_records.where(group_id: public_group_ids)
        .or(hidden_records.where(group_id: readable_member_group_ids))

      with_visible_quoted_jjaeks(readable_records, Jjaek.visible)
    end
  end

  class ProfileScope < MembershipAwareScope
    def resolve
      return scope.none unless user.present?
      return scope.all if user.global_admin?

      visible_jjaek_ids = JjaekPolicy::Scope.new(user, Jjaek.all).resolve.select(:id)
      visible_records = scope.where(id: visible_jjaek_ids)
      hidden_own_records = hidden_own_records_for_profile

      visible_records.or(hidden_own_records)
    end

    private

    def hidden_own_records_for_profile
      hidden_scope = scope.where(user_id: user.id).where.not(hidden_at: nil)
      public_group_ids = Group.active.public_group.select(:id)

      hidden_scope.where(group_id: nil)
        .or(hidden_scope.where(group_id: public_group_ids))
        .or(hidden_scope.where(group_id: readable_member_group_ids))
    end
  end

  class FeedScope < MembershipAwareScope
    def resolve
      return scope.none unless user.present?

      eligible_records = feed_records(scope)
      visible_feed_records = eligible_records.where(hidden_at: nil)
      platform_hidden_records = eligible_records
        .where.not(hidden_at: nil)
        .where(id: current_hidden_target_ids(authority: "platform"))
      readable_records = visible_feed_records.or(platform_hidden_records)
      visible_records = with_visible_quoted_jjaeks(readable_records, scope.visible)
      hidden_own_records = scope.where(user_id: user.id, group_id: nil).where.not(hidden_at: nil)

      visible_records.or(hidden_own_records)
    end

    private

    def feed_records(visible_scope)
      followee_ids = user.followee_ids
      followed_friend_ids = followee_ids & BookFriendship.connected_ids_for(user)
      ordinary_records = visible_scope.where(group_id: nil).without_profile_conversations

      personal_records = visible_scope
        .where(group_id: nil, user_id: user.id)
        .or(visible_scope.where(group_id: nil, target_user_id: user.id))
        .or(ordinary_records.where(user_id: followee_ids, visibility: Jjaek.visibilities[:public_jjaek]))
        .or(ordinary_records.where(user_id: followed_friend_ids, visibility: Jjaek.visibilities[:book_friends]))

      personal_records
    end

    def with_visible_quoted_jjaeks(records, visible_scope)
      visible_quoted_jjaek_ids = Scope.new(user, visible_scope).resolve.where(deleted_at: nil).select(:id)
      deleted_source_requotes = records.where(user_id: user.id).where.not(quoted_source_deleted_at: nil)

      records
        .where(quoted_jjaek_id: nil, quoted_source_deleted_at: nil)
        .or(records.where(quoted_jjaek_id: visible_quoted_jjaek_ids))
        .or(deleted_source_requotes)
    end
  end

  class GroupActivityScope < MembershipAwareScope
    def resolve
      return scope.none unless user.present?

      GroupContentScope.new(user, scope).resolve.where(group_id: readable_member_group_ids)
    end
  end

  private

  def group_admin_moderation_context?
    return false unless user.present? && !user.global_admin?
    return false unless record.group.present? && record.group.group_admin?(user)

    record.group.operation_active? && record.user_id != user.id
  end

  def group_admin_can_read_hidden_content?
    view_group_moderation_history?
  end

  def requote_source_context_allowed?
    return true if record.group_id.blank?

    record.group.active? && record.group.public_group?
  end

  def book_context_allowed?
    !record.requote? || record.jjaek_book_attachments.empty?
  end

  def group_context_allowed?
    return true if record.group_id.blank?

    record.group.present? && GroupPolicy.new(user, record.group).create_jjaek?
  end

  def quoted_context_allowed?
    return true if record.quoted_jjaek_id.blank?
    return false unless record.quoted_jjaek.present?
    return group_quoted_context_allowed? if record.group_id.present?

    self.class.new(user, record.quoted_jjaek).requote?
  end

  def group_quoted_context_allowed?
    source = record.quoted_jjaek
    return false unless source.persisted?
    return false if source.profile_conversation? || source.deleted? || source.requote?
    return false unless self.class.new(user, source).visible_for_interaction?
    return false if Jjaek.exists?(user_id: user.id, quoted_jjaek_id: source.id, group_id: record.group_id)

    source.group_id == record.group_id || (source.group_id.blank? && source.public_jjaek?)
  end

  def target_user_context_allowed?
    return true if record.target_user_id.blank?
    return false if record.target_user_id == user.id

    UserPolicy.new(user, record.target_user).write_jjaek?
  end

  def context_visible_to_user?
    return GroupPolicy.new(user, record.group).read_jjaeks? if record.group_id.present?

    visible_to_user?
  end

  def visible_to_user?
    return true if record.user_id == user.id
    return record.target_user_id == user.id if record.profile_conversation?
    return true if record.public_jjaek?
    return false unless record.book_friends?

    user.book_friend?(record.user) || false
  end

  def quoted_jjaek_visible_to_user?
    if record.quoted_source_deleted? && record.quoted_jjaek_id.nil?
      return record.group_id.present? || record.user_id == user.id
    end
    return true unless record.quoted_jjaek

    view_quoted_source?
  end

  def already_requoted?
    return false unless user.present? && record.persisted?

    Jjaek.exists?(user_id: user.id, quoted_jjaek_id: record.id, group_id: nil)
  end
end
