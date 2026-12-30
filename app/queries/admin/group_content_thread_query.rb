module Admin
  class GroupContentThreadQuery < ::GroupContentThreadQuery
    private

    def search_roots(scope, pattern)
      scope.joins(:user).where(
        "(jjaeks.deleted_at IS NULL AND jjaeks.content ILIKE :term) OR users.name ILIKE :term OR users.email ILIKE :term",
        term: pattern
      )
    end

    def search_comments(scope, pattern)
      scope.joins(:user).where(
        "comments.content ILIKE :term OR users.name ILIKE :term OR users.email ILIKE :term",
        term: pattern
      )
    end
  end
end
