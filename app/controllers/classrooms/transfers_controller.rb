module Classrooms
  class TransfersController < ApplicationController
    before_action :prepare_page
    helper_method :selection_path

    def new
      @query = params.permit(:q)[:q].to_s.strip
      candidates = ClassroomPolicy::TransferTargetScope.new(current_user, User.all, classroom: @classroom).resolve

      if params.key?(:target_teacher_id)
        @target_teacher = candidates.find_by(id: target_teacher_id(params))
        return if @target_teacher

        flash.now[:alert] = t("classrooms.transfer.target_unavailable")
      end
      return if @query.blank?

      handle = @query.delete_prefix("@").presence || @query
      results = candidates.where("users.name ILIKE :name OR users.handle ILIKE :pattern",
        name: SearchPattern.contains(@query), pattern: SearchPattern.contains(handle))
      if @query.match?(/\A[1-9][0-9]{0,18}\z/)
        results = results.or(candidates.where(handle: nil, id: @query))
      end
      @candidate_page = Admin::InventoryPage.new(results.includes(avatar_attachment: :blob).order(:name, :id),
        page: params[:page], fixed_per_page: 20)
    end

    def create
      attributes = params.permit(:target_teacher_id, :expected_teacher_id, :expected_teacher_assignment_version)
      target = User.find_by(id: target_teacher_id(attributes))
      RequestTransfer.new(@classroom, actor: current_user, target_teacher: target,
        expected_teacher_id: attributes[:expected_teacher_id],
        expected_teacher_assignment_version: attributes[:expected_teacher_assignment_version]).call!

      redirect_to @management_path, notice: t("classrooms.transfer.requested"), status: :see_other
    rescue RequestTransfer::StaleAction
      redirect_after_failure("classrooms.transfer.stale")
    rescue RequestTransfer::PendingRequest, ActiveRecord::RecordNotUnique
      redirect_after_failure("classrooms.transfer.pending_request")
    rescue Pundit::NotAuthorizedError
      redirect_after_failure("classrooms.transfer.target_unavailable")
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::InvalidForeignKey
      redirect_after_failure("classrooms.transfer.failed")
    end

    private

    def prepare_page
      @admin_transfer = request.path_parameters[:transfer_context] == "admin"
      scope = @admin_transfer ? ClassroomPolicy::AdminScope : ClassroomPolicy::Scope
      @classroom = policy_scope(Classroom, policy_scope_class: scope).find(params[:classroom_id])
      authorize @classroom, :transfer?
      if @admin_transfer
        @submission_path = admin_classroom_transfer_path(@classroom)
        @management_path = admin_classroom_path(@classroom)
      else
        @submission_path = classroom_transfer_path(@classroom)
        @management_path = edit_classroom_path(@classroom)
      end
    end

    def target_teacher_id(attributes)
      id = attributes[:target_teacher_id]
      id if id.is_a?(String) && id.match?(/\A[1-9][0-9]{0,18}\z/)
    end

    def result_path
      @admin_transfer ? @management_path : classrooms_path
    end

    def selection_path(**options)
      if @admin_transfer
        new_admin_classroom_transfer_path(@classroom, options)
      else
        new_classroom_transfer_path(@classroom, options)
      end
    end

    def redirect_after_failure(message_key)
      @classroom.reload
      if policy(@classroom).transfer?
        redirect_to selection_path, alert: t(message_key), status: :see_other
      else
        redirect_to result_path, alert: t("classrooms.alerts.stale_action"), status: :see_other
      end
    end
  end
end
