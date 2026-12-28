module Admin
  class ClassroomOperationModerationsController < ApplicationController
    before_action :prepare_page

    def new
      @expected_event_id = @classroom.lifecycle_events.maximum(:id)
    end

    def create
      @expected_event_id = params[:expected_event_id]
      @reason = params.slice(:classroom_operation).permit(classroom_operation: [ :reason ]).dig(:classroom_operation, :reason)
      Classrooms::ChangeLifecycle.new(@classroom, actor: current_user, operation: @operation,
                                     reason: @reason, expected_event_id: @expected_event_id).call!
      redirect_to admin_classroom_path(@classroom), notice: t("classrooms.notices.#{@operation}"), status: :see_other
    rescue Classrooms::ChangeLifecycle::StaleAction
      redirect_to admin_classroom_path(@classroom), alert: t("classrooms.alerts.stale_action"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      errors = error.record.errors
      reason_attribute = error.record.is_a?(Classroom) ? :operation_suspension_reason : :detail
      @reason_errors = errors.full_messages_for(reason_attribute)
      @operation_errors = errors.reject { |entry| entry.attribute == reason_attribute }.map(&:full_message)
      @classroom.reload
      authorize @classroom, "#{@operation}?"
      render :new, formats: :html, status: :unprocessable_content
    end

    private

    def prepare_page
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope).find(params[:classroom_id])
      @operation = request.path_parameters.fetch(:operation)
      @restore_operation = @operation == "restore_operation"
      authorize @classroom, "#{@operation}?"
    end
  end
end
