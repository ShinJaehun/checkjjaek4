class ClassroomLikePolicy < ApplicationPolicy
  def create?
    parent_access.interact?
  end

  def destroy?
    parent_access.manage_existing_interaction? && !record.classroom_jjaek.hidden? && record.authored_by?(user)
  end

  private

  def parent_access
    ClassroomJjaekPolicy.new(user, record.classroom_jjaek)
  end
end
