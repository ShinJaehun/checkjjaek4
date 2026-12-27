class MyContentHistoriesController < ApplicationController
  before_action :no_store
  rescue_from Pundit::NotAuthorizedError, with: -> { head :not_found }

  def show
    authorize current_user, :view_personal_content_history?
    if (group_id = request.path_parameters[:group_id])
      @group = Group.find(group_id)
      authorize @group, :read_public_or_member_jjaeks?
    end

    @filters = history_filters
    @history_path = @group ? group_my_content_history_path(@group) : account_content_history_path
    readable_jjaeks = policy_scope(Jjaek, policy_scope_class: JjaekPolicy::MyContentHistoryScope)
    jjaeks = readable_jjaeks.where(user: current_user, group_id: @group&.id)
    comments = policy_scope(Comment, policy_scope_class: CommentPolicy::MyContentHistoryScope)
      .joins(:jjaek).where(jjaeks: { group_id: @group&.id })
    sources = readable_jjaeks.where(hidden_at: nil, deleted_at: nil)

    @history = MyContentHistoryQuery.new(jjaeks:, comments:, sources:, filters: @filters).call
  end

  private

  def history_filters
    filters = params.permit(:q, :content, :status, :sort, :per_page, :page).to_h.symbolize_keys
    filters[:q] = filters[:q].to_s.strip.presence
    filters[:content] = "all" unless filters[:content].in?(%w[jjaeks requote comments])
    filters[:sort] = "recent" unless filters[:sort] == "oldest"
    filters.delete(:status) unless filters[:status].in?(%w[hidden deleted])
    filters[:per_page] = Admin::InventoryPage.normalize_per_page(filters[:per_page]) if filters.key?(:per_page)
    filters.compact
  end
end
