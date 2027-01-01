module Classrooms
  class TransferRequestsController < ApplicationController
    before_action :no_store
    before_action :find_transfer_request
    before_action :authorize_processing

    def accept
      process_request(:accepted) { |service| accepted_classroom_path(service.call!) }
    end

    def reject
      process_request(:rejected) do |service|
        service.reject!
        classroom_list_path
      end
    end

    def cancel
      process_request(:cancelled) do |service|
        service.cancel!
        management_path(@transfer_request.classroom)
      end
    end

    private

    def find_transfer_request
      @transfer_request = policy_scope(ClassroomTransferRequest).find(params[:id])
      authorize @transfer_request, :show?
    end

    def authorize_processing
      return redirect_after_failure(:processed) unless @transfer_request.pending?

      authorize @transfer_request, "#{action_name}?"
    end

    def process_request(status)
      destination = yield Transfer.new(@transfer_request, actor: current_user)
      redirect_to destination, notice: t("classrooms.transfer_requests.results.#{status}"), status: :see_other
    rescue Transfer::CapacityExceeded
      redirect_after_failure(:capacity)
    rescue Transfer::StaleAction
      redirect_after_failure(:processed)
    rescue Pundit::NotAuthorizedError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved
      redirect_after_failure(:unavailable)
    end

    def accepted_classroom_path(classroom)
      return classroom_path(classroom) if ClassroomFeedPolicy.new(current_user, classroom).read?

      management_path(classroom)
    end

    def management_path(classroom)
      return admin_classroom_path(classroom) if policy(classroom).admin_show?
      return edit_classroom_path(classroom) if policy(classroom).edit?

      classroom_list_path
    end

    def classroom_list_path
      policy(Classroom).index? ? classrooms_path : root_path
    end

    def redirect_after_failure(message)
      destination = if @transfer_request.requester_id == current_user.id
        management_path(@transfer_request.classroom.reload)
      else
        classroom_list_path
      end
      redirect_to destination, alert: t("classrooms.transfer_requests.#{message}"), status: :see_other
    end

    def user_not_authorized
      head :forbidden
    end
  end
end
