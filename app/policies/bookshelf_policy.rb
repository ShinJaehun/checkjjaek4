class BookshelfPolicy < ApplicationPolicy
  def show?
    return false unless user.present? && !user.global_admin?
    return false if record.user&.global_admin?
    return true if record.user_id == user.id
    return true if record.visibility_public?

    record.visibility_book_friends? && user.book_friend?(record.user)
  end

  def create?
    user.present? && !user.global_admin? && record.user_id == user.id
  end

  def update?
    create? && !record.is_default?
  end

  def destroy?
    update?
  end

  def reorder?
    user.present? && !user.global_admin?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      book_friend_ids = BookFriendship.connected_ids_for(user)

      shelves = scope.where.not(user_id: User.where(global_admin: true).select(:id))
      shelves
        .where(user_id: user.id)
        .or(shelves.where(user_id: book_friend_ids, visibility: visible_to_book_friends))
        .or(shelves.where(visibility: "public"))
    end

    private

    def visible_to_book_friends
      %w[public book_friends]
    end
  end

  class LibraryScope < Scope
    def resolve
      return scope.none unless user.present?

      bookshelves = super
      bookshelves.where(user_id: user.id).or(bookshelves.where(visibility: visible_to_book_friends))
    end
  end
end
