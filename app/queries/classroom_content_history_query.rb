class ClassroomContentHistoryQuery
  Item = Struct.new(:record, :post, keyword_init: true)

  attr_reader :page, :items

  def initialize(readable_posts:, actor_ids:, filters:, page:)
    @readable_posts = readable_posts
    @actor_ids = actor_ids
    @filters = filters
    @requested_page = page
  end

  def call
    posts, comments = filtered_content
    post_rows = posts.reselect("'post' AS record_type", "classroom_jjaeks.id AS record_id", "classroom_jjaeks.created_at")
    comment_rows = comments.reselect("'comment' AS record_type", "classroom_comments.id AS record_id", "classroom_comments.created_at")
    timeline = Arel::Nodes::TableAlias.new(post_rows.arel.union(:all, comment_rows.arel), "classroom_history")
    direction = @filters[:sort] == "oldest" ? "ASC" : "DESC"
    rows = ClassroomJjaek.from(timeline).order(Arel.sql("created_at #{direction}, record_type #{direction}, record_id #{direction}"))

    @page = Admin::InventoryPage.new(rows, page: @requested_page)
    entries = @page.records.pluck(Arel.sql("record_type"), Arel.sql("record_id")).map { |type, id| [ type, id.to_i ] }
    @items = hydrate(entries, comments)
    self
  end

  private

  def filtered_content
    posts = @readable_posts.where(@actor_ids)
    comments = ClassroomComment.where(@actor_ids).where(classroom_jjaek_id: @readable_posts.select(:id))
    posts = deleted_posts? ? posts.where.not(deleted_at: nil) : posts.where(deleted_at: nil)
    case @filters[:status]
    when "active"
      posts = posts.where(hidden_at: nil)
      comments = comments.where(hidden_at: nil)
    when "hidden"
      posts = posts.where.not(hidden_at: nil)
      comments = comments.where.not(hidden_at: nil)
    end
    posts = posts.none if @filters[:content] == "comments"
    comments = comments.none if @filters[:content] == "jjaeks" || deleted_posts?

    if @filters[:q]
      pattern = SearchPattern.contains(@filters[:q])
      posts = posts.where("classroom_jjaeks.content ILIKE ?", pattern)
      comments = comments.where("classroom_comments.content ILIKE ?", pattern)
    end

    [ posts, comments ]
  end

  def deleted_posts?
    @filters[:status] == "deleted"
  end

  def hydrate(entries, comment_scope)
    comment_ids = entries.filter_map { |type, id| id if type == "comment" }
    comments = comment_scope.where(id: comment_ids).index_by(&:id)
    post_ids = entries.filter_map { |type, id| id if type == "post" }
    posts = @readable_posts.where(id: post_ids + comments.values.map(&:classroom_jjaek_id))
      .includes(:classroom, :attached_books, :user, :target_user, :target_student, student: :classroom)
      .index_by(&:id)

    entries.filter_map do |type, id|
      if type == "comment"
        comment = comments[id]
        post = posts[comment&.classroom_jjaek_id]
        Item.new(record: comment, post:) if post
      elsif (post = posts[id]) && post.deleted? == deleted_posts?
        Item.new(record: post, post:)
      end
    end
  end
end
