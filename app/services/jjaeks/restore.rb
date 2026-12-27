module Jjaeks
  class Restore
    class Error < StandardError; end
    class InvalidState < Error; end
    class StaleAction < InvalidState; end

    def initialize(jjaek, actor:, public_reason:, expected_action_id:, internal_note: nil)
      @jjaek = jjaek
      @actor = actor
      @public_reason = public_reason
      @expected_action_id = expected_action_id
      @internal_note = internal_note
    end

    def call!
      jjaek.with_reaction_lock do
        current_hide = jjaek.current_hide_action
        raise InvalidState unless current_hide

        policy = JjaekPolicy.new(actor, jjaek)
        moderation_authority = if policy.restore?
          "platform"
        elsif policy.restore_as_group_admin?
          "group"
        else
          raise InvalidState
        end
        raise StaleAction unless expected_action_id.to_s == current_hide.id.to_s

        jjaek.update!(hidden_at: nil)
        action = ModerationAction.create!(
          target: jjaek,
          actor:,
          action_type: :restore,
          public_reason:,
          moderation_authority:,
          internal_note:,
          reversal_of: current_hide
        )
        Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids: [ jjaek.user_id ])
      end

      jjaek
    end

    private

    attr_reader :jjaek, :actor, :public_reason, :expected_action_id, :internal_note
  end
end
