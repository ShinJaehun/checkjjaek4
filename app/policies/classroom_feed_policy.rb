class ClassroomFeedPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      active = scope.where(lifecycle_status: :active, operation_suspended_at: nil)
      case user
      when Student
        return scope.none unless user.active?

        active.where(id: Student.active.where(id: user.id, classroom_id: user.classroom_id).select(:classroom_id))
      when User
        return scope.none unless user.eligible_teacher?

        teacher = User.active_accounts.where(id: user.id, teacher: true, global_admin: false, suspended_at: nil)
        active.or(scope.where(lifecycle_status: :inactive)).where(teacher_id: teacher.select(:id))
      else
        scope.none
      end
    end
  end

  class ReadScope < Scope
    def resolve
      return scope.where(lifecycle_status: %i[active inactive]) if user.is_a?(User) && user.global_admin? && user.moderation_status == :active

      super
    end
  end

  def investigate?
    user.is_a?(User) && user.global_admin? && user.moderation_status == :active && (record.active? || record.inactive?)
  end

  def read?
    show? || investigate?
  end

  def show?
    case user
    when Student
      running? && user.active? && user.classroom_id == record.id
    when User
      user.id == record.teacher_id && user.eligible_teacher? &&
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
