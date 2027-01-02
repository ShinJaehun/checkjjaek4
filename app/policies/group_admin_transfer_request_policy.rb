class GroupAdminTransferRequestPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.is_a?(User) && !user.global_admin? && user.moderation_status == :active

      scope.involving(user)
    end
  end

  def show?
    user.is_a?(User) && !user.global_admin? && user.moderation_status == :active &&
      user.id.in?([ record.requester_id, record.target_id ])
  end

  def accept?
    show? && record.pending? && record.target_id == user.id
  end

  alias_method :reject?, :accept?

  def cancel?
    show? && record.pending? && record.requester_id == user.id
  end
end
