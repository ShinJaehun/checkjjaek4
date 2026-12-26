module Classrooms
  class UpdateStudentRoster
    class StaleRoster < StandardError; end

    def initialize(classroom, actor:, rows:)
      @classroom = classroom
      @actor = actor
      @rows = rows
    end

    def call!
      actor.with_lock("FOR NO KEY UPDATE", requires_new: true) do
        classroom.with_lock do
          raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(actor, classroom).manage_students?

          students = classroom.students.active.order(:id).lock.to_a
          verify_roster!(students)
          deactivated, remaining = students.partition { |student| row(student)["deactivate"] == "1" }
          deactivated.each { |student| save_student!(student, active: false) }
          free_changed_numbers!(remaining)
          remaining.each { |student| save_student!(student, active: true) }
        end
      end
    end

    private

    attr_reader :classroom, :actor, :rows

    def row(student)
      rows.fetch(student.id.to_s)
    end

    def verify_roster!(students)
      raise StaleRoster unless students.map { |student| student.id.to_s }.sort == rows.keys.sort
      raise StaleRoster unless students.all? { |student| row(student)["updated_at"] == student.updated_at.iso8601(6) }
    end

    def free_changed_numbers!(students)
      final_numbers = students.map { |student| Integer(row(student)["student_number"].to_s, 10, exception: false) }
      occupied = (students.map(&:student_number) + final_numbers).to_set
      temporary_numbers = Student::MAX_STUDENT_NUMBER.downto(1).lazy.reject { |number| occupied.include?(number) }.to_enum

      students.zip(final_numbers).each do |student, final_number|
        next if final_number.nil? || final_number == student.student_number

        # Keep the partial unique index valid while moving the affected rows.
        student.update_columns(student_number: temporary_numbers.next)
      end
    end

    def save_student!(student, active:)
      attributes = row(student)
      student.update!(student_number: attributes["student_number"], name: attributes["name"], active:)
      return unless actor.global_admin?

      if student.saved_change_to_student_number? || student.saved_change_to_name?
        StudentManagementEvent.record!(classroom:, actor:, student:, event_type: "student_updated")
      end
      unless active
        StudentManagementEvent.record!(classroom:, actor:, student:, event_type: "student_deactivated")
      end
    end
  end
end
