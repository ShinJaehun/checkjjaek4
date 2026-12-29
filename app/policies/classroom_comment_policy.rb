class ClassroomCommentPolicy < ApplicationPolicy
  def create?
    parent_access.interact?
  end

  def update?
    destroy? && !record.hidden? && !record.classroom_jjaek.hidden?
  end

  def destroy?
    parent_access.manage_existing_interaction? && record.authored_by?(user)
  end

  private

  def parent_access
    ClassroomJjaekPolicy.new(user, record.classroom_jjaek)
  end
end
