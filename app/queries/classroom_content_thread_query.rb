class ClassroomContentThreadQuery
  PER_PAGE = 50
  SECTIONS = %w[all jjaeks comments].freeze
  STATUSES = %w[active hidden deleted].freeze
  SORT_DIRECTIONS = { "recent" => "DESC", "oldest" => "ASC" }.freeze
  FILTER_KEYS = %i[content content_q content_status content_sort all_page per_page].freeze
  ContentThread = Struct.new(:root, :comments, keyword_init: true)

  attr_reader :page, :threads, :filters

  def initialize(readable_posts:, filters:, viewer:)
    @posts = readable_posts.public_posts.reorder(nil)
    @comments = ClassroomComment.where(classroom_jjaek_id: @posts.select(:id))
    @filters = filters.to_h.symbolize_keys
    @filters[:content] = @filters[:content].presence_in(SECTIONS) || "all"
    @filters[:content_status] = @filters[:content_status].presence_in(STATUSES)
    @filters[:content_sort] = @filters[:content_sort].presence_in(SORT_DIRECTIONS.keys) || "recent"
    @filters[:content_q] = @filters[:content_q].to_s.strip.presence
    @filters.compact!
    @viewer = viewer
    @admin = viewer.global_admin?
  end

  def call
    matching = matching_threads
    @page = Admin::InventoryPage.new(matching, page: @filters[:all_page], per_page: @filters[:per_page],
      fixed_per_page: (PER_PAGE unless @admin))
    roots = ordered_roots(@page.records).includes(:classroom, :attached_books, :student, user: { avatar_attachment: :blob }).to_a
    comments_by_root = @comments.where(classroom_jjaek_id: roots.map(&:id))
      .includes(:student, user: { avatar_attachment: :blob }).order(created_at: :desc, id: :desc).group_by(&:classroom_jjaek_id)

    @threads = roots.map do |root|
      comments = comments_by_root.fetch(root.id, [])
      comments.each { |comment| comment.association(:classroom_jjaek).target = root }
      ContentThread.new(root:, comments:)
    end
    self
  end

  def current_hide(record)
    @current_hides ||= records_by_type.transform_values do |records|
      ModerationAction.current_hides(records.first.class.name, records.select(&:hidden?).map(&:id))
    end
    @current_hides.fetch(record.class.name, {})[record.id]
  end

  def history_available?(record, authorities)
    return false if authorities.blank?

    @history_authorities ||= records_by_type.transform_values do |records|
      ModerationAction.where(target_type: records.first.class.name, target_id: records.map(&:id))
        .distinct.pluck(:target_id, :moderation_authority).group_by(&:first)
    end
    @history_authorities.fetch(record.class.name).fetch(record.id, []).any? { |_, authority| authorities.include?(authority) }
  end

  private

  def records_by_type
    @records_by_type ||= threads.flat_map { |thread| [ thread.root, *thread.comments ] }.group_by { |record| record.class.name }
  end

  def matching_threads
    return @posts if @filters[:content] == "all" && @filters.values_at(:content_status, :content_q).all?(&:blank?)

    posts = @posts
    comments = @comments
    case @filters[:content_status]
    when "active"
      posts = posts.where(deleted_at: nil, hidden_at: nil)
      comments = comments.where(hidden_at: nil)
    when "hidden"
      posts = posts.where(deleted_at: nil).where.not(hidden_at: nil)
      comments = comments.where.not(hidden_at: nil)
    when "deleted"
      posts = posts.where.not(deleted_at: nil)
      comments = comments.none
    end

    if (term = @filters[:content_q])
      pattern = SearchPattern.contains(term, name: "content_q")
      posts = search(posts, pattern)
      comments = search(comments, pattern)
    end

    case @filters[:content]
    when "jjaeks" then @posts.where(id: posts.reselect(:id))
    when "comments" then @posts.where(id: comments.reselect(:classroom_jjaek_id))
    else
      @posts.where(id: posts.reselect(:id)).or(@posts.where(id: comments.reselect(:classroom_jjaek_id)))
    end
  end

  def search(scope, pattern)
    table = scope.klass.table_name
    body_scope = ClassroomContentModerationPolicy::OriginalContentScope.new(@viewer, scope).resolve
    matching_body_ids = body_scope.where("#{table}.content ILIKE ?", pattern).reselect(:id)
    authors = scope.left_joins(:user, :student)
    matches = [ "users.name ILIKE :term", "students.name ILIKE :term" ]
    matches << "users.email ILIKE :term" if @admin
    authors.where(matches.join(" OR "), term: pattern).or(authors.where(id: matching_body_ids))
  end

  def ordered_roots(scope)
    direction = SORT_DIRECTIONS.fetch(@filters[:content_sort], "DESC")
    latest_comments = @comments.group(:classroom_jjaek_id)
      .select(:classroom_jjaek_id, "MAX(classroom_comments.created_at) AS latest_comment_at")
    scope.with(latest_comments:).joins("LEFT JOIN latest_comments ON latest_comments.classroom_jjaek_id = classroom_jjaeks.id")
      .order(Arel.sql("GREATEST(classroom_jjaeks.created_at, latest_comments.latest_comment_at) #{direction}, classroom_jjaeks.id #{direction}"))
  end
end
