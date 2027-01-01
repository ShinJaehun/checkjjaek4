class ClassroomPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user&.moderation_status == :active && !user.global_admin?

      classrooms = scope.where(teacher: user)
      user.teacher? ? classrooms : classrooms.where.not(lifecycle_status: :inactive)
    end
  end

  class AdminScope < ApplicationPolicy::Scope
    def resolve
      user&.global_admin? && user.moderation_status == :active ? scope.all : scope.none
    end
  end

  class StudentManagementScope < Scope
    def resolve
      return scope.all if user&.global_admin? && user.moderation_status == :active

      super
    end
  end

  class TransferTargetScope < ApplicationPolicy::Scope
    def initialize(user, scope, classroom:)
      super(user, scope)
      @classroom = classroom
    end

    def resolve
      return scope.none unless ClassroomPolicy.new(user, @classroom).transfer?

      teachers_at_limit = Classroom.counted_towards_limit.group(:teacher_id)
        .having("COUNT(*) >= ?", Classroom::MAX_CLASSROOMS).select(:teacher_id)
      scope.active_accounts.where(teacher: true, global_admin: false, suspended_at: nil)
        .where.not(id: [ user.id, @classroom.teacher_id ]).where.not(id: teachers_at_limit)
    end
  end

  def index?
    classroom_user? && (user.teacher? || user.taught_classrooms.exists?)
  end

  def show?
    classroom_user? && owner? && (!record.inactive? || user.teacher?)
  end

  def manage?
    show? && (record.pending_approval? || record.active?)
  end

  def edit?
    manage? || view_closed_settings?
  end

  def update?
    manage? && user.teacher? && !record.operation_suspended?
  end

  def manage_content?
    user.is_a?(User) && ClassroomFeedPolicy.new(user, record).create?
  end

  def view_history?
    show? && !record.operation_suspended? && (!record.active? || user.teacher?)
  end

  def view_closed_settings?
    record.inactive? && view_history?
  end

  def view_students?
    return false unless active_user?
    return record.active? || record.inactive? if user.global_admin?

    show? && user.teacher? && (record.inactive? || (record.active? && !record.operation_suspended?))
  end

  def manage_students?
    view_students? && record.active? && !record.operation_suspended?
  end

  def create?
    user&.eligible_teacher? && user.taught_classrooms.counted_towards_limit.count < Classroom::MAX_CLASSROOMS
  end

  def admin_index?
    active_user? && user.global_admin?
  end

  def admin_show?
    admin_index?
  end

  def approve?
    admin_show? && record.pending_approval? && eligible_teacher? &&
      record.teacher.taught_classrooms.counted_towards_limit.count <= Classroom::MAX_CLASSROOMS
  end

  def reject?
    admin_show? && record.pending_approval?
  end

  def cancel?
    show? && record.pending_approval?
  end

  def suspend_operation?
    admin_show? && record.active? && !record.operation_suspended?
  end

  def restore_operation?
    admin_show? && record.operation_suspended? && eligible_teacher?
  end

  def request_operation_restoration?
    record.operation_suspended? && user&.eligible_teacher? && owner? &&
      record.transfer_requests.accepted.authority_platform.exists?(
        target_teacher_id: user.id, teacher_assignment_version: record.teacher_assignment_version - 1,
        restore_on_acceptance: false, processed_at: record.operation_suspended_at..
      )
  end

  def close?
    show? && record.active?
  end

  def transfer?
    return false unless user.is_a?(User)
    return platform_transfer? if record.operation_suspended?

    record.active? && user.eligible_teacher? && owner?
  end

  def transfer_to?(target_teacher)
    eligible_transfer_target?(target_teacher) &&
      ClassroomPolicy.new(target_teacher, record).create?
  end

  def eligible_transfer_target?(target_teacher)
    transfer? && target_teacher.is_a?(User) && target_teacher.eligible_teacher? &&
      target_teacher.id != record.teacher_id && target_teacher.id != user.id
  end

  private

  def platform_transfer?
    return false unless admin_show? && (suspension = record.current_suspension_event)

    transfer = record.lifecycle_events.teacher_transferred.order(:id).last
    # An assignment without its matching audit event cannot establish eligibility.
    return false unless record.teacher_assignment_version == (transfer&.teacher_assignment_version || 1) &&
      record.teacher_id == (transfer&.teacher_id || suspension.teacher_id)
    return suspension.teacher_id == record.teacher_id unless transfer && transfer.id > suspension.id

    transfer.transfer_authority == "platform" && !eligible_teacher?
  end

  def active_user?
    user&.moderation_status == :active
  end

  def classroom_user?
    active_user? && !user.global_admin?
  end

  def owner?
    user.id == record.teacher_id
  end

  def eligible_teacher?
    record.teacher.eligible_teacher?
  end
end
