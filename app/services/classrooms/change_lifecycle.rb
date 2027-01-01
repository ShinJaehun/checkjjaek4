module Classrooms
  class ChangeLifecycle
    class StaleAction < StandardError; end

    OPERATIONS = %w[approve reject cancel suspend_operation restore_operation close].freeze

    def initialize(classroom, actor:, operation:, expected_event_id:, reason: nil)
      @classroom = classroom
      @teacher = classroom.teacher
      @teacher_assignment_version = classroom.teacher_assignment_version
      @actor = actor == teacher ? teacher : actor
      @operation = operation.to_s
      @expected_event_id = expected_event_id
      @reason = reason.to_s.strip.presence
    end

    def call!
      User.with_relationship_locks(actor, teacher) do
        classroom.with_lock do
          raise StaleAction unless classroom.teacher_id == teacher.id &&
            classroom.teacher_assignment_version == teacher_assignment_version

          raise Pundit::NotAuthorizedError unless OPERATIONS.include?(operation) &&
            ClassroomPolicy.new(actor, classroom).public_send("#{operation}?")
          raise StaleAction unless classroom.lifecycle_events.maximum(:id).to_s == expected_event_id.to_s

          apply_operation!
        end
      end
      classroom
    end

    private

    attr_reader :classroom, :teacher, :teacher_assignment_version, :actor, :operation, :expected_event_id, :reason

    def apply_operation!
      case operation
      when "approve"
        classroom.transition!({ lifecycle_status: :active, approved_at: Time.current }, event_type: :opening_approved, actor:)
      when "reject"
        classroom.transition!({ lifecycle_status: :rejected }, event_type: :opening_rejected, actor:, detail: reason)
      when "cancel"
        classroom.transition!({ lifecycle_status: :cancelled }, event_type: :opening_cancelled, actor:)
      when "suspend_operation"
        classroom.suspend_operation!(actor:, reason:)
      when "restore_operation"
        classroom.transition!(
          { operation_suspended_at: nil, operation_suspension_reason: nil },
          event_type: :operation_restored, actor:, detail: reason
        )
      when "close"
        classroom.close_operation!(actor:, reason:)
      end
    end
  end
end
