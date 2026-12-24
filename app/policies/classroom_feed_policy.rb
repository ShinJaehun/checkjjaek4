class ClassroomFeedPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      active = scope.where(lifecycle_status: :active, operation_suspended_at: nil)
      case user
      when Student
        user.active? ? active.where(id: user.classroom_id) : scope.none
      when User
        return scope.none unless user.teacher? && user.moderation_status == :active

        active.or(scope.where(lifecycle_status: :inactive)).where(teacher_id: user.id)
      else
        scope.none
      end
    end
  end

  def show?
    case user
    when Student
      running? && user.active? && user.classroom_id == record.id
    when User
      user.id == record.teacher_id && user.teacher? && user.moderation_status == :active &&
        (running? || record.inactive?)
    else
      false
    end
  end

  def create?
    running? && show?
  end

  private

  def running?
    record.active? && !record.operation_suspended?
  end
end
