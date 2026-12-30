class GroupContentThreadQuery
  PER_PAGE = 50
  STATUSES = %w[active hidden deleted].freeze
  SORT_DIRECTIONS = { "recent" => "DESC", "oldest" => "ASC" }.freeze
  ContentThread = Struct.new(:root, :comments, :latest_activity_at, :item, keyword_init: true) do
    def entries = item ? [ item ] : [ root, *comments ]
  end

  attr_reader :records, :page, :per_page, :total_count

  def initialize(jjaek_scope:, comment_scope:, content_section:, params:, per_page: PER_PAGE)
    @jjaek_scope = jjaek_scope
    @comment_scope = comment_scope
    @content_section = content_section
    @params = params
    @per_page = per_page
  end

  def call
    prepare_scopes
    return load_individual_page unless threaded?

    apply_search
    apply_status
    @total_count = @thread_scope.distinct.count(:id)
    @page = normalized_page
    @records = hydrate(connection.select_all(page_query))
    self
  end

  def threaded? = @content_section == "all"

  def history_available?(record, authority: nil)
    @history_authorities ||= records.flat_map(&:entries).group_by { |entry| entry.class.name }.transform_values do |entries|
      ModerationAction.where(target_type: entries.first.class.name, target_id: entries.map(&:id), action_type: %i[hide restore])
        .distinct.pluck(:target_id, :moderation_authority).group_by(&:first)
    end
    actions = @history_authorities.fetch(record.class.name).fetch(record.id, [])
    authority ? actions.any? { |_, origin| origin == authority } : actions.any?
  end

  def total_pages = @total_pages

  def previous_page
    page - 1 if page > 1
  end

  def next_page
    page + 1 if page < total_pages
  end

  def first_item = total_count.zero? ? 0 : (page - 1) * per_page + 1
  def last_item = [ page * per_page, total_count ].min

  private

  def prepare_scopes
    # These relations already carry the caller's authorization and Group boundary.
    # Wrapping each in a self-table IN query repeats those scans in every filter.
    @thread_scope = @jjaek_scope.reorder(nil)
    @scoped_comments = @comment_scope.reorder(nil)
  end

  def load_individual_page
    roots, comments = status_matches(@params[:content_status])
    case @content_section
    when "group"
      roots = roots.where.not(group_id: nil).where(quoted_jjaek_id: nil, quoted_source_deleted_at: nil)
    when "requote"
      roots = roots.where.not(quoted_jjaek_id: nil).or(roots.where.not(quoted_source_deleted_at: nil))
    end

    comments_selected = @content_section == "comments"
    scope = comments_selected ? comments : roots
    if (pattern = search_pattern)
      scope = comments_selected ? search_comments(scope, pattern) : search_roots(scope, pattern)
    end
    @total_count = scope.distinct.count(:id)
    @page = normalized_page
    direction = sort_direction.downcase.to_sym
    scope = scope.distinct.order(created_at: direction, id: direction).limit(per_page).offset((page - 1) * per_page)
    @records = if comments_selected
      scope.preload(user: { avatar_attachment: :blob }, jjaek: %i[group user]).map do |comment|
        ContentThread.new(root: comment.jjaek, item: comment)
      end
    else
      scope.preload(:group, :attached_books, user: { avatar_attachment: :blob }).map { |root| ContentThread.new(root:, item: root) }
    end
    self
  end

  def apply_search
    pattern = search_pattern
    return unless pattern

    @thread_scope = threads_matching(search_roots(@thread_scope, pattern).reselect("jjaeks.id"),
      search_comments(@scoped_comments, pattern).reselect("comments.jjaek_id"))
  end

  def search_pattern
    term = @params[:content_q].to_s.strip
    SearchPattern.contains(term, name: "content_q") if term.present?
  end

  def apply_status
    return unless STATUSES.include?(@params[:content_status])
    if @params[:content_status] == "deleted"
      @thread_scope = @thread_scope.where.not(deleted_at: nil)
      return
    end

    matching_roots, matching_comments = status_matches(@params[:content_status])
    @thread_scope = threads_matching(matching_roots.reselect("jjaeks.id"), matching_comments.reselect("comments.jjaek_id"))
  end

  def status_matches(status)
    case status
    when "active"
      [
        @jjaek_scope.reorder(nil).where(deleted_at: nil, hidden_at: nil),
        @scoped_comments.where(hidden_at: nil)
      ]
    when "hidden"
      [
        @jjaek_scope.reorder(nil).where(deleted_at: nil).where.not(hidden_at: nil),
        @scoped_comments.where.not(hidden_at: nil)
      ]
    when "deleted"
      [ @jjaek_scope.reorder(nil).where.not(deleted_at: nil), @scoped_comments.none ]
    else
      [ @jjaek_scope.reorder(nil), @scoped_comments ]
    end
  end

  def threads_matching(root_ids, comment_root_ids)
    matching_ids = root_ids.reorder(nil).arel.union(comment_root_ids.reorder(nil).arel)
    @thread_scope.where(Jjaek.arel_table[:id].in(matching_ids))
  end

  def page_query
    offset = (page - 1) * per_page
    direction = sort_direction

    matching_roots = @thread_scope.reselect("jjaeks.id", "jjaeks.created_at").distinct
    page_scope = Jjaek.from("matching_roots AS jjaeks")
      .joins("LEFT JOIN latest_comments ON latest_comments.jjaek_id = jjaeks.id")
      .select(
        "jjaeks.id AS jjaek_id",
        "GREATEST(jjaeks.created_at, COALESCE(latest_comments.latest_comment_at, jjaeks.created_at)) AS latest_activity_at"
      )
      .order(Arel.sql("latest_activity_at #{direction}, jjaeks.id #{direction}"))
      .limit(per_page)
      .offset(offset)

    # Materialize once even when sparse/stale test statistics favor nested loops.
    # Aggregate ALL authorized Group comments once, not just the comment that
    # matched search/status, so latest activity and full-thread order agree.
    # Keep the relations' binds until execution instead of interpolating SQL.
    page_scope.arel.with(
      Arel::Nodes::Cte.new("matching_roots", matching_roots.arel, materialized: true),
      Arel::Nodes::Cte.new("latest_comments", latest_comments.arel, materialized: true)
    )
  end

  def sort_direction
    SORT_DIRECTIONS.fetch(@params[:content_sort].to_s, "DESC")
  end

  def latest_comments
    @scoped_comments
      .group(:jjaek_id)
      .reselect("comments.jjaek_id", "MAX(comments.created_at) AS latest_comment_at")
      .distinct(false)
  end

  def normalized_page
    requested = Integer(@params[:all_page], exception: false).to_i
    requested = 1 if requested < 1
    @total_pages = [ (total_count.to_f / per_page).ceil, 1 ].max
    [ requested, @total_pages ].min
  end

  def hydrate(rows)
    root_ids = rows.map { |row| row.fetch("jjaek_id").to_i }
    # Page IDs have already passed search/status. Recheck the original access
    # scope here without rerunning the complete thread-selection query.
    roots = @jjaek_scope.reorder(nil).where(id: root_ids).reselect("jjaeks.*")
      .includes(:group, :attached_books, user: { avatar_attachment: :blob })
      .index_by(&:id)
    comments_by_root_id = @scoped_comments.where(jjaek_id: root_ids).reselect("comments.*").distinct
      .includes(user: { avatar_attachment: :blob })
      .order(created_at: :asc, id: :asc)
      .group_by(&:jjaek_id)

    rows.filter_map do |row|
      root = roots[row.fetch("jjaek_id").to_i]
      next unless root

      comments = comments_by_root_id.fetch(root.id, [])
      comments.each { |comment| comment.association(:jjaek).target = root }
      ContentThread.new(
        root:,
        comments:,
        latest_activity_at: row.fetch("latest_activity_at")
      )
    end
  end

  def connection
    ActiveRecord::Base.connection
  end
end
