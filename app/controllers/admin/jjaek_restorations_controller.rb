module Admin
  class JjaekRestorationsController < ApplicationController
    include GroupContentReturnContext
    include ModerationRestorationFeedback

    before_action :prepare_page

    def new; end

    def create
      action_params = moderation_action_params
      @moderation_action.assign_attributes(action_params)
      Jjaeks::Restore.new(@jjaek, actor: current_user, expected_action_id: params[:expected_action_id], **action_params).call!

      redirect_to @return_path, notice: moderation_notice(:restored, detail_key: "admin.jjaeks.notices.restored")
    rescue Jjaeks::Restore::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
      @jjaek.reload
      @current_hide_action = @jjaek.current_hide_action
      message = error.is_a?(Jjaeks::Restore::StaleAction) ? "moderation.stale_restoration" : "admin.jjaeks.alerts.restore_failed"
      @error_message = restoration_error_message(error, fallback: message, form_available: @current_hide_action)
      render :new, status: :unprocessable_content
    end

    private

    def prepare_page
      @jjaek = Jjaek.find_by(id: params[:jjaek_id])
      unless @jjaek && policy(@jjaek).show?
        redirect_to root_path, alert: t("jjaeks.alerts.not_found_or_inaccessible")
        return
      end

      authorize @jjaek, :restore?
      @current_hide_action = @jjaek.current_hide_action
      @moderation_action = ModerationAction.new
      prepare_admin_group_content_return(default_path: jjaek_path(@jjaek))
    end

    def moderation_action_params
      params.require(:moderation_action).permit(:public_reason, :internal_note).to_h.symbolize_keys
    end
  end
end
