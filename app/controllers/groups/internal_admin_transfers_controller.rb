module Groups
  class InternalAdminTransfersController < ApplicationController
    USER_ID_PATTERN = /\A[1-9][0-9]{0,18}\z/

    before_action :no_store
    before_action :find_group
    before_action :redirect_pending_request, only: %i[new search confirm]

    def new
      prepare_candidates
    end

    def search
      prepare_candidates
      render :new
    end

    def confirm
      prepare_query
      @membership = @group.internal_admin_transfer_candidates.preload(user: { avatar_attachment: :blob })
        .find_by(user_id: target_id(params))
      unless @membership
        return redirect_to new_group_admin_transfer_request_path(@group, q: @query),
          alert: t("groups.internal_admin_transfer.target_unavailable"), status: :see_other
      end

      prepare_join_dates([ @membership.user_id ])
    end

    def create
      attributes = params.permit(:target_id, :expected_admin_id, :expected_admin_transfer_version)
      target = @group.active_group_memberships.includes(:user).find_by(user_id: target_id(attributes))&.user
      RequestAdminTransfer.new(@group, actor: current_user, target:, expected_admin_id: attributes[:expected_admin_id],
        expected_admin_transfer_version: attributes[:expected_admin_transfer_version]).call!

      redirect_to edit_group_path(@group), notice: t("groups.internal_admin_transfer.requested"), status: :see_other
    rescue GroupAdminTransferRequest::StaleAction
      redirect_after_failure(:stale)
    rescue RequestAdminTransfer::PendingRequest, ActiveRecord::RecordNotUnique
      redirect_after_failure(:already_pending)
    rescue Pundit::NotAuthorizedError
      redirect_after_failure(:target_unavailable)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::InvalidForeignKey, ActiveRecord::RecordNotFound
      redirect_after_failure(:request_failed)
    end

    private

    def find_group
      @group = policy_scope(Group).find(params[:group_id])
      authorize @group, :request_admin_transfer?
    end

    def redirect_pending_request
      return unless pending_request?

      redirect_to edit_group_path(@group), alert: t("groups.internal_admin_transfer.already_pending"), status: :see_other
    end

    def pending_request?
      @group.admin_transfer_requests.pending.exists?
    end

    def prepare_candidates
      prepare_query
      candidates = @group.internal_admin_transfer_candidates
      candidates = if @unsupported_query
        candidates.none
      elsif @query
        search_candidates(candidates)
      else
        candidates
      end
      candidates = candidates.preload(user: { avatar_attachment: :blob }).order("users.name", "group_memberships.id")
      @candidate_page = Admin::InventoryPage.new(candidates, page: params[:page], fixed_per_page: 20)
      prepare_join_dates(@candidate_page.records.map(&:user_id))
    end

    def prepare_query
      query = params.permit(:q)[:q].to_s.strip
      @unsupported_query = query.delete_prefix("@").include?("@")
      @query = query.presence unless @unsupported_query
    end

    def search_candidates(candidates)
      address = @query[%r{\A(?:https?://[^/\s@]+)?/users/([a-z0-9_]+)/?\z}i, 1]
      if address
        return candidates.where(users: { id: address, handle: nil }) if address.match?(USER_ID_PATTERN)

        return candidates.where(users: { handle: address.downcase })
      end

      name = SearchPattern.contains(@query)
      handle = SearchPattern.contains(@query.delete_prefix("@"))
      matches = candidates.where("users.name ILIKE :name OR users.handle ILIKE :handle", name:, handle:)
      return matches unless @query.match?(USER_ID_PATTERN)

      matches.or(candidates.where(users: { id: @query, handle: nil }))
    end

    def prepare_join_dates(user_ids)
      @joined_at_by_user_id = @group.group_membership_events
        .where(user_id: user_ids, event_type: %i[joined approved invitation_accepted])
        .group(:user_id).maximum(:created_at)
    end

    def target_id(attributes)
      id = attributes[:target_id]
      id if id.is_a?(String) && id.match?(USER_ID_PATTERN)
    end

    def redirect_after_failure(reason)
      @group.reload
      return user_not_authorized unless policy(@group).request_admin_transfer?

      destination = pending_request? ? edit_group_path(@group) : new_group_admin_transfer_request_path(@group)
      redirect_to destination, alert: t("groups.internal_admin_transfer.#{reason}"), status: :see_other
    rescue ActiveRecord::RecordNotFound
      user_not_authorized
    end

    def user_not_authorized
      redirect_to groups_path, alert: t("groups.internal_admin_transfer.not_allowed"), status: :see_other
    end
  end
end
