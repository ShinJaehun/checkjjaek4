module Classrooms
  class TeacherAccountChanges
    # These operations run inside the caller's transaction with the teacher row already locked.
    def self.registration_revoked!(teacher, actor:)
      suspend_active!(teacher, actor:, cause: "teacher_registration_revoked")
      cancel_pending!(teacher, actor:, cause: "teacher_registration_revoked")
    end

    def self.account_suspended!(teacher, actor:)
      suspend_active!(teacher, actor:, cause: "account_suspended")
    end

    def self.account_withdrawn!(teacher)
      cancel_pending!(teacher, actor: teacher, cause: "account_withdrawn")
    end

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
