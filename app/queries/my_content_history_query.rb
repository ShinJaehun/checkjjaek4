class MyContentHistoryQuery
  attr_reader :records, :photo_summaries

  def initialize(jjaeks:, comments:, sources:, filters:, restricted: false)
    @jjaeks = jjaeks
    @comments = comments
    @source_scope = sources
    @filters = filters
    @restricted = restricted
  end

  def call
    entries = page.records.pluck(Arel.sql("record_type"), Arel.sql("record_id"))
    @records = hydrate(entries.map { |kind, id| [ kind, id.to_i ] })
    @sources = load_sources
    @photo_summaries = load_photo_summaries
    self
  end

  def page
    return @page if @page

    apply_status
    apply_search unless @filters[:status] == "deleted"
    apply_kind

    rows = Jjaek.from(content_history_source)
    direction = @filters[:sort] == "oldest" ? "ASC" : "DESC"
    rows = rows.order(Arel.sql("created_at #{direction}, record_type #{direction}, record_id #{direction}"))
    @page = Admin::InventoryPage.new(rows, page: @filters[:page], per_page: @filters[:per_page])
  end

  def source_for(record)
    @sources[source_id(record)]
  end

  private

  def apply_status
    if @filters[:status] == "deleted"
      @jjaeks = @jjaeks.where.not(deleted_at: nil)
      @jjaeks = @jjaeks.none if @filters[:q].present?
      @comments = @comments.none
      return
    end

    @jjaeks = @jjaeks.where(deleted_at: nil)
    case @filters[:status]
    when "hidden"
      @jjaeks = @jjaeks.where.not(hidden_at: nil)
      hidden_comments = @comments.where.not(hidden_at: nil)
      @comments = @restricted ? hidden_comments.or(@comments.where.not(jjaeks: { hidden_at: nil })) : hidden_comments
    when "active"
      exclude_hidden_bodies if @restricted
    end
  end

  def apply_search
    return if @filters[:q].blank?

    exclude_hidden_bodies if @restricted
    pattern = SearchPattern.contains(@filters[:q])
    @jjaeks = @jjaeks.where("jjaeks.content ILIKE ?", pattern)
    @comments = @comments.where("comments.content ILIKE ?", pattern)
  end

  def exclude_hidden_bodies
    @jjaeks = @jjaeks.where(hidden_at: nil)
    @comments = @comments.where(hidden_at: nil, jjaeks: { hidden_at: nil })
  end

  def apply_kind
    case @filters[:content]
    when "jjaeks"
      @jjaeks = @jjaeks.where(quoted_jjaek_id: nil, quoted_source_deleted_at: nil)
      @comments = @comments.none
    when "requote"
      @jjaeks = @jjaeks.where.not(quoted_jjaek_id: nil).or(@jjaeks.where.not(quoted_source_deleted_at: nil))
      @comments = @comments.none
    when "comments"
      @jjaeks = @jjaeks.none
    end
  end

  def content_history_source
    jjaek_rows = @jjaeks.reselect("'Jjaek' AS record_type", "jjaeks.id AS record_id", "jjaeks.created_at")
    comment_rows = @comments.reselect("'Comment' AS record_type", "comments.id AS record_id", "comments.created_at")
    union = jjaek_rows.arel.union(:all, comment_rows.arel)
    Arel::Nodes::TableAlias.new(union, "content_history")
  end

  def hydrate(rows)
    jjaek_ids = rows.filter_map { |kind, id| id if kind == "Jjaek" }
    comment_ids = rows.filter_map { |kind, id| id if kind == "Comment" }
    jjaeks = @jjaeks.where(id: jjaek_ids)
    comments = @comments.where(id: comment_ids)
    if @restricted
      jjaeks = jjaeks.select(:id, :user_id, :group_id, :created_at, :hidden_at, :deleted_at,
                             :quoted_jjaek_id, :quoted_source_deleted_at,
                             "CASE WHEN jjaeks.hidden_at IS NULL THEN jjaeks.content END AS content")
      comments = comments.select(:id, :user_id, :jjaek_id, :created_at, :hidden_at,
                                 "jjaeks.hidden_at AS parent_hidden_at",
                                 "CASE WHEN comments.hidden_at IS NULL AND jjaeks.hidden_at IS NULL THEN comments.content END AS content")
    elsif @filters[:status] != "deleted"
      jjaeks = jjaeks.preload(:attached_books)
    end

    jjaeks_by_id = jjaeks.index_by(&:id)
    comments_by_id = comments.index_by(&:id)
    if @restricted
      ActiveRecord::Associations::Preloader.new(records: jjaeks_by_id.values.reject(&:hidden?), associations: :attached_books).call
    end

    rows.filter_map { |kind, id| (kind == "Jjaek" ? jjaeks_by_id : comments_by_id)[id] }
  end

  def source_id(record)
    return record.jjaek_id if record.is_a?(Comment)

    record.quoted_jjaek_id unless record.deleted?
  end

  def load_sources
    return {} if @restricted

    ids = @records.filter_map { |record| source_id(record) }.uniq
    return {} if ids.empty?

    @source_scope.where(id: ids).joins(:user).pluck(:id, "users.name", :content)
      .to_h { |id, author, content| [ id, { author:, content: } ] }
  end

  def load_photo_summaries
    records = @records.grep(Jjaek).reject(&:deleted?)
    records = records.reject(&:hidden?) if @restricted
    ids = records.map(&:id)
    return {} if ids.empty?

    ActiveStorage::Attachment.joins(:blob)
      .where(record_type: "Jjaek", name: "photos", record_id: ids)
      .group(:record_id)
      .pluck(:record_id, Arel.sql("COUNT(*)"), Arel.sql("SUM(active_storage_blobs.byte_size)"))
      .to_h { |id, count, bytes| [ id, { count:, bytes: } ] }
  end
end
