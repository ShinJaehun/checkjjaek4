module GroupMemberships
  class SuspendActivity
    class Error < StandardError; end
    class InvalidState < Error; end

    def initialize(membership, actor:, public_reason:, internal_note: nil)
      @membership = membership
      @actor = actor
      @public_reason = public_reason
      @internal_note = internal_note
    end

    def call!
      membership.group.with_lock do
        membership.with_lock do
          raise InvalidState unless membership.group.active? && membership.group.operation_active? && membership.active? &&
            membership.moderation_status_normal?
          raise InvalidState unless membership.group.group_admin?(actor)
          raise InvalidState if membership.user_id == membership.group.group_admin_id

          membership.update!(moderation_status: :activity_suspended)
          action = ModerationAction.create!(
            target: membership,
            actor:,
            action_type: :suspend_activity,
            public_reason:,
            internal_note:
          )
          membership.group.admin_transfer_requests.where(target_id: membership.user_id)
            .cancel_pending!(reason: :target_activity_suspended, actor:, authority: :group_admin)
          Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids: [ membership.user_id ])
        end
      end

      membership
    end

    private

    attr_reader :membership, :actor, :public_reason, :internal_note
  end
end
