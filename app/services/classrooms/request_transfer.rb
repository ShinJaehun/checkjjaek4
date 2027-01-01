module Classrooms
  class RequestTransfer
    class StaleAction < StandardError; end
    class PendingRequest < StandardError; end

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
          raise PendingRequest if classroom.transfer_requests.pending.exists?

          classroom.transfer_requests.create!(requester: actor, previous_teacher:, target_teacher:,
            teacher_assignment_version: classroom.teacher_assignment_version,
            authority: classroom.operation_suspended? ? :platform : :classroom)
        end
      end
    end

    private

    attr_reader :classroom, :actor, :target_teacher, :expected_teacher_id, :expected_teacher_assignment_version
  end
end
