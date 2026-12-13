module Users
  class RestoreAccount
    class Error < StandardError; end
    class InvalidState < Error; end
    class StaleAction < InvalidState; end

    def initialize(user, actor:, public_reason:, expected_action_id:, internal_note: nil)
      @user = user
      @actor = actor
      @public_reason = public_reason
      @expected_action_id = expected_action_id
      @internal_note = internal_note
    end

    def call!
      User.transaction do
        user.with_lock do
          raise InvalidState unless UserPolicy.new(actor, user).restore?

          suspension = user.current_suspension_action
          raise InvalidState if suspension.nil?
          raise StaleAction unless expected_action_id.to_s == suspension.id.to_s

          user.update!(suspended_at: nil)
          action = ModerationAction.create!(
            target: user,
            actor:,
            action_type: :restore,
            public_reason:,
            internal_note:,
            reversal_of: suspension
          )
          Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids: [ user.id ])
        end
      end

      user
    end

    private

    attr_reader :user, :actor, :public_reason, :expected_action_id, :internal_note
  end
end
