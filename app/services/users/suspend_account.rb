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
        # Group actions holding a Group lock can still write foreign keys to this User.
        user.with_lock("FOR NO KEY UPDATE") do
          raise InvalidState unless UserPolicy.new(actor, user).suspend?
          raise InvalidState unless User::SUSPENSION_REASONS.include?(public_reason)

          GroupAdminTransferRequest.cancel_pending_for_account!(user, actor:, change: :suspended)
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
