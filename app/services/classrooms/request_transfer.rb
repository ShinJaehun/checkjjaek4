module Classrooms
  class RequestTransfer
    class StaleAction < StandardError; end
    class PendingRequest < StandardError; end

    def initialize(classroom, actor:, target_teacher:, expected_teacher_id:, expected_teacher_assignment_version:,
                   expected_suspension_event_id: nil, restore_on_acceptance: false)
      @classroom = classroom
      @actor = actor
      @target_teacher = target_teacher
      @expected_teacher_id = expected_teacher_id
      @expected_teacher_assignment_version = expected_teacher_assignment_version
      @expected_suspension_event_id = expected_suspension_event_id
      @restore_on_acceptance = restore_on_acceptance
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
          if classroom.operation_suspended?
            suspension_id = classroom.current_suspension_event&.id
            raise StaleAction unless suspension_id && suspension_id.to_s == expected_suspension_event_id.to_s
          end
          raise Pundit::NotAuthorizedError if restore_on_acceptance && !classroom.operation_suspended?
          raise PendingRequest if classroom.transfer_requests.pending.exists?

          request = classroom.transfer_requests.create!(requester: actor, previous_teacher:, target_teacher:,
            teacher_assignment_version: classroom.teacher_assignment_version,
            authority: classroom.operation_suspended? ? :platform : :classroom, restore_on_acceptance:)
          ClassroomLifecycleEvent.create!(classroom:, teacher: previous_teacher, actor:, event_type: :teacher_transfer_requested,
            transfer_request: request, created_at: request.created_at)
          request
        end
      end
    end

    private

    attr_reader :classroom, :actor, :target_teacher, :expected_teacher_id, :expected_teacher_assignment_version,
                :expected_suspension_event_id, :restore_on_acceptance
  end
end
