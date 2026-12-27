class BookshelfEntryPolicy < ApplicationPolicy
  def index?
    user.present? && !user.global_admin?
  end

  def show?
    create?
  end

  def create?
    index? && record.user_id == user.id
  end

  def update?
    create?
  end

  def move?
    create?
  end

  def bulk_move?
    index?
  end

  def reorder?
    index?
  end

  def destroy?
    create?
  end

  def bulk_destroy?
    index?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      scope.where(user_id: user.id)
    end
  end

  # Reading metadata is limited to owners and accepted book friends, even on public shelves.
  class ReadingStateScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present? && !user.global_admin?

      entries = scope.joins(:bookshelf).where.not(user_id: User.where(global_admin: true).select(:id))
      entries.where(user_id: user.id).or(
        entries.where(user_id: BookFriendship.connected_ids_for(user),
                      bookshelves: { visibility: %w[public book_friends] })
      )
    end
  end

  class ProfileScope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user.present?

      book_friend_ids = user.global_admin? ? [] : BookFriendship.connected_ids_for(user)
      entries = scope.joins(:bookshelf).where.not(user_id: User.where(global_admin: true).select(:id))
      scoped_entries =
        entries
          .where(bookshelf_entries: { user_id: user.id })
          .or(
            entries
              .where(
                bookshelf_entries: { user_id: book_friend_ids },
                bookshelves: { visibility: visible_to_book_friends }
              )
          )
          .or(entries.where(bookshelves: { visibility: "public" }))

      scoped_entries
    end

    private

    def visible_to_book_friends
      %w[public book_friends]
    end
  end
end
