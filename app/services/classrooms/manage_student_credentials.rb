module Classrooms
  class ManageStudentCredentials
    def initialize(classroom, actor:)
      @classroom = classroom
      @actor = actor
    end

    def read_pin!(student_id)
      with_access do
        student = classroom.students.find(student_id)
        record!("pin_viewed", student:)
        { name: student.name, number: student.student_number, pin: student.student_pin }
      end
    end

    def change_pin!(student_id, pin:)
      with_access do
        student = classroom.students.lock.find(student_id)
        student.replace_pin!(pin)
        record!("pin_changed", student:)
      end
    end

    def reset_pin!(student_id)
      with_access do
        student = classroom.students.lock.find(student_id)
        reset_student_pin!(student)
        record!("pin_reset", student:)
      end
    end

    def reset_pins!
      with_access do
        students = classroom.students.active.order(:id).lock.to_a
        students.each { |student| reset_student_pin!(student) }
        record!("pins_reset", student_ids: students.map(&:id))
      end
    end

    def unlock!(student_id)
      with_access do
        student = classroom.students.lock.find(student_id)
        attempts = StudentLoginAttempt.where(student:)
        next false unless attempts.currently_blocked.exists?

        attempts.delete_all
        record!("login_unlocked", student:)
        true
      end
    end

    def login_token!(event_type:)
      with_access do
        record!(event_type)
        classroom.student_login_token
      end
    end

    def regenerate_token!
      with_access do
        classroom.update!(student_login_token: SecureRandom.urlsafe_base64(32))
        record!("login_token_regenerated")
      end
    end

    def login_information!(event_type:, student_id: nil)
      with_access do
        scope = classroom.students.active.in_roster_order
        students = student_id ? [ scope.find(student_id) ] : scope.to_a
        information = students.map do |student|
          { name: student.name, number: student.student_number, pin: student.student_pin }
        end
        record!(event_type, student_ids: students.map(&:id))
        { token: classroom.student_login_token, students: information }
      end
    end

    private

    attr_reader :classroom, :actor

    def with_access
      actor.with_lock("FOR NO KEY UPDATE") do
        classroom.with_lock do
          raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(actor, classroom).manage_students?

          yield
        end
      end
    end

    def reset_student_pin!(student)
      pin = Student.generate_pin
      pin = Student.generate_pin while student.authenticates_pin?(pin)
      student.replace_pin!(pin)
    end

    def record!(event_type, student: nil, student_ids: [])
      StudentManagementEvent.record!(classroom:, actor:, event_type:, student:, student_ids:)
    end
  end
end
