module GroupListContext
  private

  def prepare_group_list
    hidden_group_ids = current_user.group_list_hidings.select(:group_id)
    groups = policy_scope(Group, policy_scope_class: GroupPolicy::MembershipScope).where.not(id: hidden_group_ids)
    memberships = GroupMembership.displayed_for(user: current_user, groups:)
      .preload(group: { group_admin: { avatar_attachment: :blob } }).to_a
    @groups = memberships.map(&:group)
    @profile_image_group_ids = policy_scope(Group).where(id: @groups.map(&:id)).pluck(:id).to_set
    ActiveRecord::Associations::Preloader.new(
      records: @groups.select { |group| @profile_image_group_ids.include?(group.id) },
      associations: :profile_image_attachment
    ).call
    @memberships_by_group_id = memberships.index_by(&:group_id)
    prepare_group_card_members
    managed_approval_group_ids = @groups.select { |group| group.approval_group? && group.group_admin?(current_user) }.map(&:id)
    @pending_membership_counts = GroupMembership.pending.where(group_id: managed_approval_group_ids)
      .group(:group_id).count
    past_group_scope = policy_scope(Group, policy_scope_class: GroupPolicy::PastMembershipScope)
      .where.not(id: hidden_group_ids)
    @past_group_states = {}
    if past_group_scope.exists?
      past_groups = past_group_scope
        .select(:id, :name, :group_type, :lifecycle_status, :operation_suspended_at, :closed_at, :brand_color)
        .preload(:profile_image_attachment)
        .index_by(&:id)
      @past_group_states = GroupMembershipEvent.past_states_for(user: current_user, groups: past_groups.values)
      @groups.concat(@past_group_states.keys.map { |id| past_groups.fetch(id) })
    end
    @can_manage_group_list = @groups.size >= 2 || @past_group_states.any? || current_user.group_list_hidings.exists? ||
      memberships.any?(&:removable_from_list?)
  end

  def prepare_group_card_members
    @active_member_counts_by_group_id = {}
    @member_previews_by_group_id = {}
    return if @groups.empty?

    GroupMembership.card_previews_for(group_ids: @groups.map(&:id)).each do |membership|
      @active_member_counts_by_group_id[membership.group_id] = membership[:active_member_count].to_i
      (@member_previews_by_group_id[membership.group_id] ||= []) << membership.user
    end
  end
end
