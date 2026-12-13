module Groups
  class RestoreOperation
    class Error < StandardError; end
    class InvalidState < Error; end
    class StaleAction < InvalidState; end

    def initialize(group, actor:, public_reason:, expected_action_id:, internal_note: nil)
      @group = group
      @actor = actor
      @public_reason = public_reason
      @expected_action_id = expected_action_id
      @internal_note = internal_note
    end

    def call!
      group.with_lock do
        raise InvalidState unless GroupPolicy.new(actor, group).restore_operation?

        original_action = group.current_operation_suspension_action
        raise InvalidState unless original_action
        raise StaleAction unless expected_action_id.to_s == original_action.id.to_s

        recipient_ids = group.group_memberships.active.distinct.pluck(:user_id)
        action = ModerationAction.create!(
          target: group,
          actor:,
          action_type: :restore_group_operation,
          public_reason:,
          internal_note:,
          reversal_of: original_action
        )
        group.update!(operation_suspended_at: nil)
        Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids:)
      end
      group
    end

    private

    attr_reader :group, :actor, :public_reason, :expected_action_id, :internal_note
  end
end
