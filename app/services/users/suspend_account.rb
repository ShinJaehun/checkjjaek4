module Users
  class SuspendAccount
    class Error < StandardError; end
    class InvalidState < Error; end

    def initialize(user, actor:, public_reason:, internal_note: nil)
      @user = user
      @actor = actor
      @public_reason = public_reason
      @internal_note = internal_note
    end

    def call!
      User.transaction do
        user.with_lock do
          raise InvalidState unless UserPolicy.new(actor, user).suspend?
          raise InvalidState unless User::SUSPENSION_REASONS.include?(public_reason)

          user.update!(suspended_at: Time.current)
          action = ModerationAction.create!(
            target: user,
            actor:,
            action_type: :suspend,
            public_reason:,
            internal_note:
          )
          Classrooms::TeacherAccountChanges.account_suspended!(user, actor:)
          Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids: [ user.id ])
        end
      end

      user
    end

    private

    attr_reader :user, :actor, :public_reason, :internal_note
  end
end
