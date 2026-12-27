module ContentHistoryContext
  HISTORY_FILTER_KEYS = %i[q content status sort per_page page].freeze

  private

  def history_filters(restricted: false)
    filters = params.slice(*HISTORY_FILTER_KEYS).permit(*HISTORY_FILTER_KEYS).to_h.symbolize_keys
    filters[:q] = filters[:q].to_s.strip.presence
    filters[:content] = "all" unless filters[:content].in?(%w[jjaeks requote comments])
    filters[:sort] = "recent" unless filters[:sort] == "oldest"
    statuses = restricted ? %w[active hidden] : %w[hidden deleted]
    filters.delete(:status) unless filters[:status].in?(statuses)
    filters[:per_page] = Admin::InventoryPage.normalize_per_page(filters[:per_page]) if filters.key?(:per_page)
    filters.compact
  end

  def group_cleanup_history(group, filters)
    jjaeks = policy_scope(Jjaek, policy_scope_class: JjaekPolicy::GroupCleanupScope).where(group_id: group.id)
    comments = policy_scope(Comment, policy_scope_class: CommentPolicy::GroupCleanupScope).where(jjaeks: { group_id: group.id })
    MyContentHistoryQuery.new(jjaeks:, comments:, sources: Jjaek.none, filters:, restricted: true)
  end

  def group_cleanup_return_path(group, default_content: nil)
    filters = history_filters(restricted: true).select { |key, _value| params.key?(key) }
    filters[:content] ||= default_content if default_content
    if filters.key?(:page)
      requested_page = Integer(filters[:page], exception: false).to_i
      filters[:page] = requested_page > 1 ? group_cleanup_history(group, filters).page.page : 1
    end
    group_path(group.id, filters)
  end
end
