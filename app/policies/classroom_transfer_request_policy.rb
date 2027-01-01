class ClassroomTransferRequestPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.is_a?(User) && user.moderation_status == :active

      scope.where(requester_id: user.id).or(scope.where(target_teacher_id: user.id))
    end
  end

  def show?
    (participant?(record.requester_id) || participant?(record.target_teacher_id)) && user.moderation_status == :active
  end

  def accept?
    record.pending? && participant?(record.target_teacher_id)
  end

  alias_method :reject?, :accept?

  def cancel?
    record.pending? && participant?(record.requester_id)
  end

  private

  def participant?(participant_id)
    user.is_a?(User) && user.id == participant_id
  end
end
