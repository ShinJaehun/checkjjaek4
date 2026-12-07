class MyContentHistoryQuery
  attr_reader :page, :records, :photo_summaries

  def initialize(jjaeks:, comments:, sources:, filters:)
    @jjaeks = jjaeks
    @comments = comments
    @source_scope = sources
    @filters = filters
  end

  def call
    apply_status
    apply_search unless @filters[:status] == "deleted"
    apply_kind

    rows = Jjaek.from(content_history_source)
    direction = @filters[:sort] == "oldest" ? "ASC" : "DESC"
    rows = rows.order(Arel.sql("created_at #{direction}, record_type #{direction}, record_id #{direction}"))
    @page = Admin::InventoryPage.new(rows, page: @filters[:page], per_page: @filters[:per_page])
    entries = @page.records.pluck(Arel.sql("record_type"), Arel.sql("record_id"))
    @records = hydrate(entries.map { |kind, id| [ kind, id.to_i ] })
    @sources = load_sources
    @photo_summaries = load_photo_summaries
    self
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
    return unless @filters[:status] == "hidden"

    @jjaeks = @jjaeks.where.not(hidden_at: nil)
    @comments = @comments.where.not(hidden_at: nil)
  end

  def apply_search
    return if @filters[:q].blank?

    pattern = "%#{ActiveRecord::Base.sanitize_sql_like(@filters[:q])}%"
    @jjaeks = @jjaeks.where("jjaeks.content ILIKE ?", pattern)
    @comments = @comments.where("comments.content ILIKE ?", pattern)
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
    jjaeks = jjaeks.preload(:attached_books) unless @filters[:status] == "deleted"
    jjaeks_by_id = jjaeks.index_by(&:id)
    comments_by_id = @comments.where(id: comment_ids).index_by(&:id)

    rows.filter_map { |kind, id| (kind == "Jjaek" ? jjaeks_by_id : comments_by_id)[id] }
  end

  def source_id(record)
    return record.jjaek_id if record.is_a?(Comment)

    record.quoted_jjaek_id unless record.deleted?
  end

  def load_sources
    ids = @records.filter_map { |record| source_id(record) }.uniq
    return {} if ids.empty?

    @source_scope.where(id: ids).joins(:user).pluck(:id, "users.name", :content)
      .to_h { |id, author, content| [ id, { author:, content: } ] }
  end

  def load_photo_summaries
    ids = @records.grep(Jjaek).reject(&:deleted?).map(&:id)
    return {} if ids.empty?

    ActiveStorage::Attachment.joins(:blob)
      .where(record_type: "Jjaek", name: "photos", record_id: ids)
      .group(:record_id)
      .pluck(:record_id, Arel.sql("COUNT(*)"), Arel.sql("SUM(active_storage_blobs.byte_size)"))
      .to_h { |id, count, bytes| [ id, { count:, bytes: } ] }
  end
end
