class ClassroomCommentPolicy < ApplicationPolicy
  def create?
    parent_access.interact?
  end

  def update?
    parent_access.manage_existing_interaction? && record.authored_by?(user)
  end

  alias_method :destroy?, :update?

  private

  def parent_access
    ClassroomJjaekPolicy.new(user, record.classroom_jjaek)
  end
end
