module Classrooms
  class RegisterStudents
    class InvalidCount < StandardError; end

    attr_reader :students

    def initialize(classroom, actor:, names:, student_pin: nil, student_number: nil)
      @classroom = classroom
      @actor = actor
      @names = Array(names)
      @student_pin = student_pin
      @student_number = student_number
      @students = []
    end

    def call!
      actor.with_lock("FOR NO KEY UPDATE") do
        classroom.with_lock do
          raise Pundit::NotAuthorizedError unless ClassroomPolicy.new(actor, classroom).manage_students?
          raise InvalidCount if names.empty? || names.size > classroom.remaining_student_capacity

          next_number = classroom.next_student_number
          avatar_counts = classroom.students.active.group(:avatar_key).count
          @students = names.each_with_index.map do |name, index|
            avatar_key = least_used_avatar(avatar_counts)
            avatar_counts[avatar_key] = avatar_counts.fetch(avatar_key, 0) + 1
            number = names.one? && !@student_number.nil? ? @student_number : next_number + index
            classroom.students.build(name:, student_number: number, avatar_key:,
                                     student_pin: names.one? ? @student_pin : nil)
          end
          students.each(&:save!)
          if actor.global_admin?
            StudentManagementEvent.record!(classroom:, actor:, event_type: "students_registered", student_ids: students.map(&:id))
          end
        end
      end
      students
    end

    private

    attr_reader :classroom, :actor, :names

    def least_used_avatar(counts)
      minimum = Student::AVATAR_KEYS.map { |key| counts.fetch(key, 0) }.min
      Student::AVATAR_KEYS.select { |key| counts.fetch(key, 0) == minimum }.sample
    end
  end
end
