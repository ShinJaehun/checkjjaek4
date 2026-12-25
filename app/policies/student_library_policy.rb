class StudentLibraryPolicy < ApplicationPolicy
  class Scope < ClassroomStudentProfilePolicy::Scope
  end

  def show?
    ClassroomStudentProfilePolicy.new(user, record).show?
  end

  def manage?
    StudentPolicy.new(user, record).show?
  end
end
