class ClassroomFeedPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      active = scope.where(lifecycle_status: :active, operation_suspended_at: nil)
      case user
      when Student
        return scope.none unless user.active?

        active.where(id: Student.active.where(id: user.id, classroom_id: user.classroom_id).select(:classroom_id))
      when User
        return scope.none unless user.teacher? && user.moderation_status == :active

        teacher = User.active_accounts.where(id: user.id, teacher: true, suspended_at: nil)
        active.or(scope.where(lifecycle_status: :inactive)).where(teacher_id: teacher.select(:id))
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
