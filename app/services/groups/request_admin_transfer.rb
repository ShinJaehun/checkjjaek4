module Groups
  class RequestAdminTransfer
    class PendingRequest < StandardError; end

    def initialize(group, actor:, target:, expected_admin_id:, expected_admin_transfer_version:)
      @group = group
      @actor = actor
      @target = target
      @expected_admin_id = expected_admin_id
      @expected_admin_transfer_version = expected_admin_transfer_version
    end

    def call!
      raise Pundit::NotAuthorizedError unless actor.is_a?(User) && actor.persisted? &&
        target.is_a?(User) && target.persisted?

      User.with_relationship_locks(actor, target) do
        group.with_lock(requires_new: true) do
          raise GroupAdminTransferRequest::StaleAction unless group.group_admin_id.to_s == expected_admin_id.to_s &&
            group.admin_transfer_version.to_s == expected_admin_transfer_version.to_s

          membership = group.group_memberships.active.lock.find_by(user: target)
          raise Pundit::NotAuthorizedError unless group.can_request_admin_transfer?(actor) &&
            group.eligible_internal_admin_transfer_target?(target, membership:)
          raise PendingRequest if group.admin_transfer_requests.pending.exists?

          request = group.admin_transfer_requests.create!(requester: actor, target:,
            admin_transfer_version: group.admin_transfer_version)
          event = request.events.create!(event_type: :requested, actor:, authority: :group_admin, created_at: request.created_at)
          Notifications::GroupAdminTransferNotifier.schedule(event:)
          request
        end
      end
    end

    private

    attr_reader :group, :actor, :target, :expected_admin_id, :expected_admin_transfer_version
  end
end
