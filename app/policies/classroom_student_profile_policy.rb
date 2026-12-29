class ClassroomStudentProfilePolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      classrooms = ClassroomFeedPolicy::ReadScope.new(user, Classroom.all).resolve
      students = scope.where(classroom_id: classrooms.select(:id))
      user.is_a?(Student) ? students.active : students
    end
  end

  def show?
    classroom_access.read? && (user.is_a?(User) || record.active?)
  end

  def create_private_jjaek?
    user.is_a?(User) && record.active? && classroom_access.create?
  end

  private

  def classroom_access
    ClassroomFeedPolicy.new(user, record.classroom)
  end
end
