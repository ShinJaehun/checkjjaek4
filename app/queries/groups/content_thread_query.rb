module Groups
  class ContentThreadQuery < ::GroupContentThreadQuery
    def initialize(group:, viewer:, jjaek_scope:, comment_scope:, content_section:, params:)
      super(
        jjaek_scope: jjaek_scope.where(group_id: group.id),
        comment_scope: comment_scope.where(jjaek_id: group.jjaeks.select(:id)),
        content_section:,
        params:
      )
      @viewer = viewer
      @group = group
    end

    def current_hide(record)
      @current_hides ||= records.flat_map(&:entries).select(&:hidden?).group_by(&:class).transform_values do |entries|
        ModerationAction.current_hides(entries.first.class.name, entries.map(&:id))
      end
      @current_hides.fetch(record.class, {})[record.id]
    end

    private

    def search_roots(scope, pattern)
      originals = searchable_originals(scope).joins(:user)
      matching_names = originals.where("users.name ILIKE ?", pattern)
      matching_content = originals.where(deleted_at: nil).where("jjaeks.content ILIKE ?", pattern)
      matching_names.or(matching_content)
    end

    def search_comments(scope, pattern)
      originals = searchable_originals(scope).joins(:user)
      originals.where("users.name ILIKE ?", pattern).or(originals.where("comments.content ILIKE ?", pattern))
    end

    def searchable_originals(scope)
      return scope if GroupPolicy.new(@viewer, @group).read_content_as_group_admin?

      scope.where(hidden_at: nil)
    end
  end
end
