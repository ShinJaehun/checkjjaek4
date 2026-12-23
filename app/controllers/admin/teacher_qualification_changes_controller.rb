module Admin
  class TeacherQualificationChangesController < ApplicationController
    before_action :prepare_user

    def new
      @change = TeacherQualificationChange.new(action: @user.teacher? ? :revoke : :grant)
      @expected_change_id = @user.teacher_qualification_changes.maximum(:id)
    end

    def create
      @change = TeacherQualificationChange.new(change_params)
      @expected_change_id = params[:expected_change_id]
      Users::ChangeTeacherQualification.new(
        @user, actor: current_user, action: @change.action, reason: @change.reason,
        expected_change_id: @expected_change_id
      ).call!

      redirect_to admin_user_path(@user), notice: t("admin.users.teacher_qualification.notices.#{@change.action}"),
                  status: :see_other
    rescue Users::ChangeTeacherQualification::InvalidState
      redirect_to admin_user_path(@user), alert: t("admin.users.teacher_qualification.stale_change"),
                  status: :see_other
    rescue ActiveRecord::RecordInvalid
      @user.reload
      @error_message = t("admin.users.teacher_qualification.failed")
      render :new, formats: :html, status: :unprocessable_content
    end

    private

    def prepare_user
      @user = User.find_by_public_param!(params[:user_id])
      authorize @user, :manage_teacher_qualification?
      @has_administered_groups = @user.administered_groups.exists?
    end

    def change_params
      params.require(:teacher_qualification_change).permit(:action, :reason)
    end
  end
end
