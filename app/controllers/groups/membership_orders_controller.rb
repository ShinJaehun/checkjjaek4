module Groups
  class MembershipOrdersController < ApplicationController
    include GroupListContext

    def show
      authorize Group, :manage_membership_order?
      return redirect_to groups_path unless turbo_frame_request?

      expires_now
      prepare_memberships
    end

    def update
      authorize Group, :manage_membership_order?
      membership_order.save!(version: params[:version], draft: params[:draft])
      respond_to do |format|
        format.turbo_stream { render_management(:saved) }
        format.html { redirect_to groups_path, notice: t("groups.membership_order.saved"), status: :see_other }
      end
    rescue GroupMembership::InvalidOrder, ActiveRecord::RecordInvalid, ActiveRecord::Deadlocked
      respond_to do |format|
        format.turbo_stream { render_management(:failed, status: :unprocessable_content) }
        format.html do
          prepare_memberships
          render :show, locals: { result: :failed }, status: :unprocessable_content
        end
      end
    end

    private

    def membership_order
      @membership_order ||= MembershipOrder.new(
        user: current_user,
        current_groups: policy_scope(Group, policy_scope_class: GroupPolicy::MembershipScope),
        past_groups: policy_scope(Group, policy_scope_class: GroupPolicy::PastMembershipScope)
      )
    end

    def prepare_memberships
      state = membership_order.state
      hidden_ids = state.hidden_group_ids.to_set
      hidden_memberships, @order_memberships = state.memberships.partition { |membership| hidden_ids.include?(membership.group_id) }
      @hidden_memberships_by_group_id = hidden_memberships.index_by(&:group_id)
      hidden_past_groups, @order_past_groups = state.past_groups
        .partition { |group| group.id.in?(hidden_ids) }
      @hidden_groups = hidden_memberships.map(&:group) + hidden_past_groups
      @order_past_states = state.past_states
      @order_ranks = state.groups.map(&:id).each_with_index.to_h
      @order_version = state.version(current_user.id)
      @order_draft = { membership_ids: state.membership_ids, excluded_group_ids: state.excluded_group_ids }
      groups = state.groups
      @order_profile_image_group_ids = policy_scope(Group).where(id: groups.map(&:id)).pluck(:id).to_set
      ActiveRecord::Associations::Preloader.new(
        records: groups.select { |group| @order_profile_image_group_ids.include?(group.id) },
        associations: :profile_image_attachment
      ).call
      @removable_group_ids = state.memberships.select(&:removable_from_list?).map(&:group_id).to_set
    end

    def render_management(result, status: :ok)
      streams = []
      if result == :saved
        prepare_group_list
        streams << turbo_stream.replace("my-groups-list", partial: "groups/my_groups_list")
        flash.now[:notice] = t("groups.membership_order.saved")
        streams << turbo_stream.update("flash-messages", partial: "shared/flash")
      else
        prepare_memberships
      end
      streams << turbo_stream.replace("group-membership-order-content", partial: "groups/membership_orders/content", locals: { result: })
      render turbo_stream: streams, status:
    end
  end
end
