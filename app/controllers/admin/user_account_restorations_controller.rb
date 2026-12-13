module Admin
  class UserAccountRestorationsController < ApplicationController
    include ModerationRestorationFeedback

    before_action :prepare_page

    def new; end

    def create
      action_params = moderation_action_params
      @moderation_action.assign_attributes(action_params)
      Users::RestoreAccount.new(@user, actor: current_user, expected_action_id: params[:expected_action_id], **action_params).call!

      redirect_to admin_user_path(@user), notice: t("admin.users.notices.restored")
    rescue Users::RestoreAccount::Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => error
      @user.reload
      @current_suspension_action = @user.current_suspension_action
      message = error.is_a?(Users::RestoreAccount::StaleAction) ? "moderation.stale_restoration" : "admin.users.alerts.restore_failed"
      @error_message = restoration_error_message(error, fallback: message, form_available: @current_suspension_action)
      render :new, status: :unprocessable_content
    end

    private

    def prepare_page
      @user = User.find_by_public_param!(params[:user_id])
      authorize @user, :restore?
      @has_administered_groups = @user.administered_groups.exists?
      @current_suspension_action = @user.current_suspension_action
      @moderation_action = ModerationAction.new
    end

    def moderation_action_params
      params.require(:moderation_action).permit(:public_reason, :internal_note).to_h.symbolize_keys
    end
  end
end
