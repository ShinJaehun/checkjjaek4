module Classrooms
  class Transfer
    class StaleAction < StandardError; end

    def initialize(classroom, actor:, target_teacher:, expected_teacher_id:, expected_teacher_assignment_version:)
      @classroom = classroom
      @actor = actor
      @target_teacher = target_teacher
      @expected_teacher_id = expected_teacher_id
      @expected_teacher_assignment_version = expected_teacher_assignment_version
    end

    def call!
      raise Pundit::NotAuthorizedError unless actor.is_a?(User) && actor.persisted? &&
        target_teacher.is_a?(User) && target_teacher.persisted?

      previous_teacher = classroom.teacher
      User.with_relationship_locks(actor, previous_teacher, target_teacher) do
        classroom.with_lock(requires_new: true) do
          raise StaleAction unless classroom.teacher_id == previous_teacher.id &&
            classroom.teacher_id.to_s == expected_teacher_id.to_s &&
            classroom.teacher_assignment_version.to_s == expected_teacher_assignment_version.to_s
          raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(actor, classroom).transfer_to?(target_teacher)

          transfer!(previous_teacher)
        end
      end
      classroom
    end

    private

    attr_reader :classroom, :actor, :target_teacher, :expected_teacher_id, :expected_teacher_assignment_version

    def transfer!(previous_teacher)
      now = Time.current
      previous_version = classroom.teacher_assignment_version
      new_version = previous_version + 1
      authority = classroom.operation_suspended? ? "platform" : "classroom"

      # Keep teacher changes confined to this locked operation. Ordinary model updates reject them.
      raise StaleAction unless classroom.update_columns(
        teacher_id: target_teacher.id, teacher_assignment_version: new_version, updated_at: now
      )
      ClassroomLifecycleEvent.create!(
        classroom:, event_type: :teacher_transferred, actor:, teacher: target_teacher, previous_teacher:,
        transfer_authority: authority, previous_teacher_assignment_version: previous_version,
        teacher_assignment_version: new_version, created_at: now
      )
    end
  end
end
