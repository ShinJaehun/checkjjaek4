module Comments
  class GroupRestorationsController < ApplicationController
    include GroupContentReturnContext
    include ModerationRestorationFeedback

    before_action :prepare_page

    def new; end

    def create
      action_params = moderation_action_params
      @moderation_action.assign_attributes(action_params)
      Comments::Restore.new(@comment, actor: current_user, expected_action_id: params[:expected_action_id], **action_params).call!

      redirect_to @return_path, notice: moderation_notice(:restored, detail_key: "comments.moderation.notices.restored")
    rescue Comments::Restore::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
      @comment.reload
      @current_hide_action = @comment.current_hide_action
      message = error.is_a?(Comments::Restore::StaleAction) ? "moderation.stale_restoration" : "comments.moderation.alerts.restore_failed"
      @error_message = restoration_error_message(error, fallback: message, form_available: @current_hide_action&.group_authority?)
      render :new, status: :unprocessable_content
    end

    private

    def prepare_page
      @jjaek = Jjaek.find(params[:jjaek_id])
      authorize @jjaek, :show?

      @comment = @jjaek.comments.find_by(id: params[:comment_id])
      unless @comment
        redirect_to jjaek_path(@jjaek), alert: t("comments.moderation.alerts.stale_action")
        return
      end

      authorize @comment, :restore_as_group_admin?
      @current_hide_action = @comment.current_hide_action
      @moderation_action = ModerationAction.new
      prepare_group_content_return(default_path: jjaek_path(@jjaek, anchor: ActionView::RecordIdentifier.dom_id(@comment)))
    end

    def moderation_action_params
      params.require(:moderation_action).permit(:public_reason, :internal_note).to_h.symbolize_keys
    end
  end
end
