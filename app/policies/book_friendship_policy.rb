class BookFriendshipPolicy < ApplicationPolicy
  def create?
    user.present? && !user.global_admin? && user.active_account? && record.addressee&.active_account? &&
      !record.addressee.global_admin? && record.addressee.accepts_book_friend_requests? &&
      record.requester_id == user.id && record.addressee_id != user.id
  end

  def accept?
    user.present? && !user.global_admin? && record.addressee_id == user.id &&
      record.pending? && !record.requester.global_admin?
  end

  def destroy?
    user.present? && !user.global_admin? && [ record.requester_id, record.addressee_id ].include?(user.id)
  end
end
