module Classrooms
  class ModerateContent
    class StaleAction < StandardError; end

    def initialize(target, actor:, operation:, expected_action_id: nil, public_reason: nil, internal_note: nil)
      @target = target
      @actor = actor
      @operation = operation
      @expected_action_id = expected_action_id
      @public_reason = public_reason.to_s.strip
      @internal_note = internal_note.to_s.strip.presence
    end

    def call!
      raise Pundit::NotAuthorizedError unless actor.is_a?(User)

      post = target.is_a?(ClassroomComment) ? target.classroom_jjaek : target
      classroom = post.classroom
      actor.with_lock("FOR NO KEY UPDATE") do
        classroom.with_lock do
          post.with_lock do
            post.association(:classroom).target = classroom
            if target == post
              apply!
            else
              target.with_lock do
                target.association(:classroom_jjaek).target = post
                apply!
              end
            end
          end
        end
      end
    end

    private

    attr_reader :target, :actor, :operation, :expected_action_id, :public_reason, :internal_note

    def apply!
      policy = ClassroomContentModerationPolicy.new(actor, target)
      authority = policy.authority
      raise Pundit::NotAuthorizedError unless authority

      hidden_at = case operation
      when "hide"
        raise StaleAction unless policy.hide? && expected_action_id.to_s == target.moderation_actions.maximum(:id).to_s
        raise StaleAction if ModerationAction.current_hide_for(target)

        Time.current
      when "restore"
        hide = ModerationAction.current_hide_for(target)
        raise StaleAction unless hide && expected_action_id.to_s == hide.id.to_s && target.hidden?
        raise Pundit::NotAuthorizedError unless policy.restore? { hide }

        nil
      else
        raise Pundit::NotAuthorizedError
      end

      # Persist the locked state explicitly so stale column metadata cannot omit it from the update.
      raise StaleAction unless target.update_columns(hidden_at:, touch: true)

      action = ModerationAction.create!(target:, actor:, action_type: operation, moderation_authority: authority,
                                        public_reason:, internal_note:, reversal_of: hide)
      recipient = target.author
      Notifications::ModerationNotifier.schedule(moderation_action: action, recipient_ids: [ recipient.id ],
                                                 recipient_class: recipient.class)
      action
    end
  end
end
