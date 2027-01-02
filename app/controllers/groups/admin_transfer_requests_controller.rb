module Groups
  class AdminTransferRequestsController < ApplicationController
    before_action :no_store
    before_action :find_request
    before_action :authorize_processing

    def accept
      process_request(:accepted) do
        group = @transfer_request.group
        group.accept_admin_transfer!(@transfer_request, by: current_user)
        policy(group).show? ? group_path(group) : groups_path
      end
    end

    def reject
      process_request(:rejected) do
        @transfer_request.reject!(by: current_user)
        groups_path
      end
    end

    def cancel
      process_request(:cancelled) do
        @transfer_request.cancel!(by: current_user)
        requester_destination
      end
    end

    private

    def find_request
      @transfer_request = policy_scope(GroupAdminTransferRequest).find(params[:id])
      authorize @transfer_request, :show?
    end

    def authorize_processing
      return redirect_after_failure unless @transfer_request.pending?

      authorize @transfer_request, "#{action_name}?"
    end

    def process_request(result)
      destination = yield
      redirect_to destination, notice: t("groups.internal_admin_transfer.results.#{result}"), status: :see_other
    rescue GroupAdminTransferRequest::StaleAction, Pundit::NotAuthorizedError,
           ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotFound
      redirect_after_failure
    end

    def redirect_after_failure
      @transfer_request.reload

      reason = if @transfer_request.automatically_cancelled?
        :automatically_cancelled
      elsif @transfer_request.pending?
        :unavailable
      else
        :processed
      end
      redirect_to requester_destination, alert: t("groups.internal_admin_transfer.#{reason}"), status: :see_other
    rescue ActiveRecord::RecordNotFound
      redirect_to groups_path, alert: t("groups.internal_admin_transfer.unavailable"), status: :see_other
    end

    def requester_destination
      group = @transfer_request.group.reload
      return edit_group_path(group) if @transfer_request.requester_id == current_user.id && policy(group).edit?

      groups_path
    end

    def user_not_authorized
      head :forbidden
    end
  end
end
