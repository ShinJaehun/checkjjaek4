module Classrooms
  class Transfer
    class StaleAction < StandardError; end
    class CapacityExceeded < Pundit::NotAuthorizedError; end

    def initialize(request, actor:)
      @request = request
      @actor = actor
    end

    def call!
      with_pending_request(:accept?) do
        expected_authority = classroom.operation_suspended? ? "platform" : "classroom"
        raise StaleAction unless classroom.teacher_id == request.previous_teacher_id &&
          classroom.teacher_assignment_version == request.teacher_assignment_version && request.authority == expected_authority
        policy = ClassroomPolicy.new(request.requester, classroom)
        target = request.target_teacher
        unless policy.transfer_to?(target)
          raise CapacityExceeded if policy.eligible_transfer_target?(target)

          raise Pundit::NotAuthorizedError
        end

        now = Time.current
        # Restoration cancels pending platform requests.
        request.update!(status: :accepted, processed_by: actor, processed_at: now)
        transfer!(now)
        restore_operation! if request.restore_on_acceptance?
      end
      classroom
    end

    def reject!
      with_pending_request(:reject?) do
        now = Time.current
        request.update!(status: :rejected, processed_by: actor, processed_at: now)
        request.record_event!(:teacher_transfer_rejected, actor:, created_at: now)
      end
      request
    end

    def cancel!
      with_pending_request(:cancel?) do
        now = Time.current
        request.update!(status: :cancelled, processed_by: actor, processed_at: now)
        request.record_event!(:teacher_transfer_cancelled, actor:, created_at: now)
      end
      request
    end

    private

    attr_reader :request, :actor

    def classroom
      @classroom ||= request.classroom
    end

    def with_pending_request(action)
      raise Pundit::NotAuthorizedError unless request.is_a?(ClassroomTransferRequest) && request.persisted? &&
        actor.is_a?(User) && actor.persisted?

      User.with_relationship_locks(request.requester, request.previous_teacher, request.target_teacher) do
        classroom.with_lock(requires_new: true) do
          request.with_lock do
            raise StaleAction unless request.pending?
            raise Pundit::NotAuthorizedError unless ClassroomTransferRequestPolicy.new(actor, request).public_send(action)

            yield
          end
        end
      end
    end

    def transfer!(now)
      previous_version = request.teacher_assignment_version
      new_version = previous_version + 1

      # Keep teacher changes confined to this locked operation. Ordinary model updates reject them.
      raise StaleAction unless classroom.update_columns(
        teacher_id: request.target_teacher_id, teacher_assignment_version: new_version,
        operation_restoration_requested_at: nil, updated_at: now
      )
      request.record_event!(
        :teacher_transferred, actor: request.requester, teacher: request.target_teacher,
        previous_teacher: request.previous_teacher, transfer_authority: request.authority,
        previous_teacher_assignment_version: previous_version, teacher_assignment_version: new_version,
        created_at: now
      )
    end

    def restore_operation!
      requester = request.requester
      raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(requester, classroom).restore_operation?

      classroom.restore_operation!(actor: requester, cause: "transfer_accepted")
    end
  end
end
