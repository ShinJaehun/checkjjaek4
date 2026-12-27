class MyContentHistoriesController < ApplicationController
  include ContentHistoryContext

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
end
