class ClassroomTransferRequestPolicy < ApplicationPolicy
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
