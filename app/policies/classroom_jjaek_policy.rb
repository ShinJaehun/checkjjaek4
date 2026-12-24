class ClassroomJjaekPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      classrooms = ClassroomFeedPolicy::Scope.new(user, Classroom.all).resolve
      scope.where(classroom_id: classrooms.select(:id))
    end
  end

  def show?
    classroom_access.show?
  end

  def create?
    classroom_access.create?
  end

  def update?
    create? && !record.deleted? && record.authored_by?(user)
  end

  alias_method :destroy?, :update?

  def interact?
    create? && !record.deleted?
  end

  private

  def classroom_access
    ClassroomFeedPolicy.new(user, record.classroom)
  end
end
