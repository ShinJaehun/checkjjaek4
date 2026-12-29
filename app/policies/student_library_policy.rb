class StudentLibraryPolicy < ApplicationPolicy
  class Scope < ClassroomStudentProfilePolicy::Scope
    def resolve
      return scope.none if user.is_a?(User) && user.global_admin?

      super
    end
  end

  def show?
    return false if user.is_a?(User) && user.global_admin?

    ClassroomStudentProfilePolicy.new(user, record).show?
  end

  def manage?
    StudentPolicy.new(user, record).show?
  end
end
