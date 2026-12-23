module Users
  class ChangeTeacherQualification
    class InvalidState < StandardError; end

    def initialize(user, actor:, action:, reason: nil, expected_change_id:)
      @user = user
      @actor = actor == user ? user : actor
      @action = action.to_s
      @reason = reason.to_s.strip.presence
      @expected_change_id = expected_change_id
    end

    def call!
      User.with_relationship_locks(actor, user) do
        raise Pundit::NotAuthorizedError unless UserPolicy.new(actor, user).manage_teacher_qualification?
        raise InvalidState unless action.in?(%w[grant revoke]) && user.teacher? != (action == "grant")
        raise InvalidState unless user.teacher_qualification_changes.maximum(:id).to_s == expected_change_id.to_s

        user.update!(teacher: action == "grant")
        TeacherQualificationChange.create!(user:, actor:, action:, reason:)
        Classrooms::TeacherAccountChanges.registration_revoked!(user, actor:) if action == "revoke"
      end

      user
    end

    private

    attr_reader :user, :actor, :action, :reason, :expected_change_id
  end
end
