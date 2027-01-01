module Classrooms
  class TeacherAccountChanges
    # These operations run inside the caller's transaction with the teacher row already locked.
    def self.registration_revoked!(teacher, actor:)
      incoming = ClassroomTransferRequest.pending.where(target_teacher: teacher)
      outgoing = ClassroomTransferRequest.pending.authority_classroom.where(requester: teacher)
      lock_affected_classrooms!(incoming.or(outgoing), owned: teacher.taught_classrooms.counted_towards_limit)
      incoming.cancel_pending!(reason: "target_qualification_revoked", actor:)
      outgoing.cancel_pending!(reason: "requester_qualification_revoked", actor:)
      suspend_active!(teacher, actor:, cause: "teacher_registration_revoked")
      cancel_pending!(teacher, actor:, cause: "teacher_registration_revoked")
    end

    def self.account_suspended!(teacher, actor:)
      incoming = ClassroomTransferRequest.pending.where(target_teacher: teacher)
      lock_affected_classrooms!(incoming, owned: teacher.taught_classrooms.active)
      incoming.cancel_pending!(reason: "target_account_suspended", actor:)
      suspend_active!(teacher, actor:, cause: "account_suspended")
    end

    def self.account_withdrawn!(teacher)
      incoming = ClassroomTransferRequest.pending.where(target_teacher: teacher)
      lock_affected_classrooms!(incoming, owned: teacher.taught_classrooms.pending_approval)
      incoming.cancel_pending!(reason: "target_account_withdrawn", actor: teacher)
      cancel_pending!(teacher, actor: teacher, cause: "account_withdrawn")
    end

    def self.admin_role_revoked!(administrator)
      outgoing = ClassroomTransferRequest.pending.authority_platform.where(requester: administrator)
      lock_affected_classrooms!(outgoing)
      outgoing.cancel_pending!(reason: "requester_admin_role_revoked")
    end

    def self.lock_affected_classrooms!(requests, owned: Classroom.none)
      # Take all affected classroom locks in order before writing any request rows.
      Classroom.where(id: owned.select(:id)).or(Classroom.where(id: requests.select(:classroom_id))).order(:id).lock.load
    end
    private_class_method :lock_affected_classrooms!

    def self.suspend_active!(teacher, actor:, cause:)
      teacher.taught_classrooms.active.where(operation_suspended_at: nil).order(:id).lock.each do |classroom|
        classroom.suspend_operation!(actor:, reason: cause, cause:)
      end
    end
    private_class_method :suspend_active!

    def self.cancel_pending!(teacher, actor:, cause:)
      teacher.taught_classrooms.pending_approval.order(:id).lock.each do |classroom|
        classroom.transition!(
          { lifecycle_status: :cancelled }, event_type: :opening_cancelled, actor:, detail: cause, cause:
        )
      end
    end
    private_class_method :cancel_pending!
  end
end
