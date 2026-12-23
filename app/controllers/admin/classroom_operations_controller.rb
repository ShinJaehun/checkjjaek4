module Admin
  class ClassroomOperationsController < ApplicationController
    before_action :prepare_operation

    def new
      @expected_event_id = @classroom.lifecycle_events.maximum(:id)
    end

    def create
      @expected_event_id = params[:expected_event_id]
      @reason = params.fetch(:classroom_operation, ActionController::Parameters.new).permit(:reason)[:reason]
      Classrooms::ChangeLifecycle.new(@classroom, actor: current_user, operation: @operation,
                                     reason: @reason, expected_event_id: @expected_event_id).call!
      redirect_to admin_classroom_path(@classroom), notice: t("classrooms.notices.#{@operation}"), status: :see_other
    rescue Classrooms::ChangeLifecycle::StaleAction
      redirect_to admin_classroom_path(@classroom), alert: t("classrooms.alerts.stale_action"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      @error_messages = error.record.errors.full_messages
      @classroom.reload
      render :new, formats: :html, status: :unprocessable_content
    end

    private

    def prepare_operation
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope).find(params[:classroom_id])
      @operation = params[:operation].to_s
      raise Pundit::NotAuthorizedError unless @operation.in?(%w[approve reject suspend_operation restore_operation])

      authorize @classroom, "#{@operation}?"
    end
  end
end
