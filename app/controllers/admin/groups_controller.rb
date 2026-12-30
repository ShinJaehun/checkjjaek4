module Admin
  class GroupsController < ApplicationController
    def index
      authorize Group, :view_admin_inventory?
      groups = policy_scope(Group, policy_scope_class: GroupPolicy::AdminInventoryScope)
      scope = GroupInventoryQuery.new(groups, params).call.includes(group_admin: { avatar_attachment: :blob })
      @inventory_page = InventoryPage.new(scope, page: params[:page], per_page: params[:per_page])
      @groups = @inventory_page.records.with_attached_profile_image
      @latest_activities_by_group_id = LatestContentActivityQuery.new(
        owner_type: :group,
        owner_ids: @groups.map(&:id)
      ).call
    end

    def show
      @group = Group.find(params[:id])
      authorize @group, :view_admin_details?
      @lifecycle_events = @group.lifecycle_events.includes(:actor)
      @operation_moderation_actions = ModerationAction
        .where(target: @group, action_type: %i[suspend_group_operation restore_group_operation])
        .includes(:actor)
        .to_a
      @can_suspend_operation = policy(@group).suspend_operation?
      @can_restore_operation = policy(@group).restore_operation?
      @active_member_count = active_member_count
      @return_params = group_detail_return_params
    end

    def content
      @group = Group.find(params[:id])
      authorize @group, :view_admin_details?
      @active_member_count = active_member_count
      @content_section = permitted_content_section
      @detail_return_params = group_detail_return_params
      @content_filter_params = @detail_return_params.slice(:content_q, :content_status, :content_sort, :per_page)
      @return_params = @detail_return_params.except(*GroupContentReturnContext::FILTER_KEYS)

      jjaeks = policy_scope(Jjaek, policy_scope_class: JjaekPolicy::AdminInventoryScope)
        .where(group: @group)

      comments = policy_scope(Comment, policy_scope_class: CommentPolicy::AdminInventoryScope)
        .joins(:jjaek)
        .where(jjaeks: { group_id: @group.id })

      @thread_page = GroupContentThreadQuery.new(
        jjaek_scope: jjaeks,
        comment_scope: comments,
        content_section: @content_section,
        params:,
        per_page: InventoryPage.normalize_per_page(params[:per_page])
      ).call
      @content_threads = @thread_page.records
      @moderation_return_params = @detail_return_params.to_h.merge(return_to: "admin_group_content")
      @direct_linkable_roots = @content_threads.map(&:root).uniq.to_h { |root| [ root.id, policy(root).show? ] }
    end

    private

    def active_member_count
      @group.active_group_memberships.where.not(user_id: @group.group_admin_id).count
    end

    def group_detail_return_params
      GroupContentReturnContext.admin_filter_params(params)
    end

    def permitted_content_section
      section = params[:content].to_s
      %w[group requote comments].include?(section) ? section : "all"
    end
  end
end
