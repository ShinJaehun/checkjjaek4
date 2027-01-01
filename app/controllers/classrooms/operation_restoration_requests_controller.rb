module Classrooms
  class OperationRestorationRequestsController < ApplicationController
    def create
      classroom = policy_scope(Classroom).find(params[:classroom_id])
      User.with_relationship_locks(current_user) do
        classroom.with_lock do
          authorize classroom, :request_operation_restoration?
          if classroom.teacher_assignment_version.to_s != params[:expected_teacher_assignment_version]
            raise ChangeLifecycle::StaleAction
          end

          classroom.update!(operation_restoration_requested_at: Time.current) unless classroom.operation_restoration_requested_at
        end
      end

      redirect_to edit_classroom_path(classroom), notice: t("classrooms.restoration_request.pending"), status: :see_other
    rescue ChangeLifecycle::StaleAction
      redirect_to edit_classroom_path(classroom), alert: t("classrooms.alerts.stale_action"), status: :see_other
    end
  end
end
