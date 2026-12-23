module Classrooms
  class OperationsController < ApplicationController
    before_action :prepare_operation

    def new
      @expected_event_id = @classroom.lifecycle_events.maximum(:id)
    end

    def create
      @expected_event_id = params[:expected_event_id]
      @reason = params.fetch(:classroom_operation, ActionController::Parameters.new).permit(:reason)[:reason]
      ChangeLifecycle.new(@classroom, actor: current_user, operation: @operation,
                          reason: @reason, expected_event_id: @expected_event_id).call!
      redirect_to result_path, notice: t("classrooms.notices.#{@operation}"), status: :see_other
    rescue ChangeLifecycle::StaleAction
      redirect_to result_path, alert: t("classrooms.alerts.stale_action"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      @error_messages = error.record.errors.full_messages
      @classroom.reload
      render :new, formats: :html, status: :unprocessable_content
    end

    private

    def result_path
      policy(@classroom).show? ? classroom_path(@classroom) : classrooms_path
    end

    def prepare_operation
      @classroom = policy_scope(Classroom).find(params[:classroom_id])
      @operation = params[:operation].to_s
      raise Pundit::NotAuthorizedError unless @operation.in?(%w[cancel close])

      authorize @classroom, "#{@operation}?"
    end
  end
end
