module Classrooms
  class TransfersController < ApplicationController
    USER_ID_PATTERN = /\A[1-9][0-9]{0,18}\z/

    before_action :no_store
    before_action :prepare_page
    before_action :redirect_pending_request, only: %i[new search]
    helper_method :selection_path

    def new
      prepare_candidates
    end

    def search
      prepare_candidates
      render :new
    end

    def create
      attributes = params.permit(:target_teacher_id, :expected_teacher_id, :expected_teacher_assignment_version,
                                 :expected_suspension_event_id, :restore_on_acceptance)
      target = User.find_by(id: target_teacher_id(attributes))
      RequestTransfer.new(@classroom, actor: current_user, target_teacher: target,
        expected_teacher_id: attributes[:expected_teacher_id],
        expected_teacher_assignment_version: attributes[:expected_teacher_assignment_version],
        expected_suspension_event_id: attributes[:expected_suspension_event_id],
        restore_on_acceptance: attributes[:restore_on_acceptance] == "1").call!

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

    def prepare_candidates
      query = params.permit(:q)[:q].to_s.strip
      email_search = query.delete_prefix("@").include?("@")
      @query = query unless email_search
      candidates = ClassroomPolicy::TransferTargetScope.new(current_user, User.all, classroom: @classroom).resolve

      if params.key?(:target_teacher_id)
        @target_teacher = candidates.find_by(id: target_teacher_id(params))
        return if @target_teacher

        flash.now[:alert] = t("classrooms.transfer.target_unavailable")
      end
      return if query.blank?

      matches = email_search ? candidates.where(email: query.downcase) : public_matches(candidates, query)
      results = matches.select(:id, :name, :handle, :created_at, :teacher, :global_admin, :suspended_at, :withdrawn_at, :default_avatar_index)
        .includes(avatar_attachment: :blob).order(:name, :id)
      @candidate_page = Admin::InventoryPage.new(results, page: params[:page], fixed_per_page: 20)
      ids = @candidate_page.records.map(&:id)
      @registration_dates = TeacherQualificationChange.grant.where(user_id: ids).group(:user_id).maximum(:created_at)
    end

    def public_matches(candidates, query)
      address = query[%r{\A(?:https?://[^/\s@]+)?/users/([a-z0-9_]+)/?\z}i, 1]
      if address
        return candidates.where(id: address) if address.match?(USER_ID_PATTERN)

        return candidates.where(handle: address.downcase)
      end

      handle = query.delete_prefix("@").presence || query
      results = candidates.where("users.name ILIKE :name OR users.handle ILIKE :pattern",
        name: SearchPattern.contains(query), pattern: SearchPattern.contains(handle))
      query.match?(USER_ID_PATTERN) ? results.or(candidates.where(handle: nil, id: query)) : results
    end

    def prepare_page
      @admin_transfer = request.path_parameters[:transfer_context] == "admin"
      scope = @admin_transfer ? ClassroomPolicy::AdminScope : ClassroomPolicy::Scope
      @classroom = policy_scope(Classroom, policy_scope_class: scope).find(params[:classroom_id])
      authorize @classroom, :transfer?
      if @admin_transfer
        @submission_path = admin_classroom_transfer_path(@classroom)
        @search_path = search_admin_classroom_transfer_path(@classroom)
        @management_path = admin_classroom_path(@classroom)
      else
        @submission_path = classroom_transfer_path(@classroom)
        @search_path = search_classroom_transfer_path(@classroom)
        @management_path = edit_classroom_path(@classroom)
      end
    end

    def redirect_pending_request
      redirect_to @management_path, status: :see_other if pending_transfer?
    end

    def pending_transfer?
      policy_scope(@classroom.transfer_requests).pending.exists?(requester: current_user)
    end

    def target_teacher_id(attributes)
      id = attributes[:target_teacher_id]
      id if id.is_a?(String) && id.match?(USER_ID_PATTERN)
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
        redirect_to(pending_transfer? ? @management_path : selection_path, alert: t(message_key), status: :see_other)
      else
        redirect_to result_path, alert: t("classrooms.alerts.stale_action"), status: :see_other
      end
    end
  end
end
