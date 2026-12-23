module Classrooms
  class UpdateStudent
    def initialize(student, actor:)
      @student = student
      @classroom = student.classroom
      @actor = actor
    end

    def call!(attributes)
      with_management_lock do
        student.update!(attributes.slice(:name, :student_number))
        record_admin_event!("student_updated")
      end
    end

    def deactivate!
      with_management_lock do
        next unless student.active?

        student.update!(active: false)
        record_admin_event!("student_deactivated")
      end
    end

    def reactivate!(student_number: nil)
      with_management_lock do
        next if student.active?

        if classroom.remaining_student_capacity.zero?
          student.errors.add(:base, I18n.t("students.errors.capacity", maximum: Classroom::MAX_ACTIVE_STUDENTS))
          raise ActiveRecord::RecordInvalid.new(student)
        end

        student.update!(active: true, student_number: student_number.nil? ? student.student_number : student_number)
        record_admin_event!("student_reactivated")
      end
    end

    private

    attr_reader :student, :classroom, :actor

    def record_admin_event!(event_type)
      return unless actor.global_admin?

      StudentManagementEvent.record!(classroom:, actor:, student:, event_type:)
    end

    def with_management_lock
      actor.with_lock("FOR NO KEY UPDATE") do
        classroom.with_lock do
          raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(actor, classroom).manage_students?

          student.with_lock do
            raise Pundit::NotAuthorizedError unless student.classroom_id == classroom.id

            yield
          end
        end
      end
      student
    end
  end
end
