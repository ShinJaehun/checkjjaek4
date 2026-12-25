class StudentBookActivityPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      students = StudentLibraryPolicy::Scope.new(user, Student.all).resolve
      scope.where(student_id: students.select(:id)).where.not(student_bookshelf_entry_id: nil)
    end
  end
end
