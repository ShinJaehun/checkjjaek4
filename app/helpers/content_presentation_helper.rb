module ContentPresentationHelper
  TIMELINE_BADGE_CLASSES = {
    "general" => "bg-sky-100 text-sky-800",
    "group_general" => "bg-emerald-100 text-emerald-800",
    "requote" => "bg-violet-100 text-violet-800",
    "comments" => "bg-amber-100 text-amber-900"
  }.freeze

  def timeline_content_kind_key(kind, context: nil)
    return "comments" if kind.is_a?(Comment)
    if kind.is_a?(Jjaek)
      return "requote" if kind.requote?

      return kind.group_id.present? ? "group_general" : "general"
    end
    return "comments" if kind.to_s == "comments"
    return "requote" if kind.to_s == "requote"
    return "group_general" if context == :group || kind.to_s.in?(%w[group group_general])

    "general"
  end

  def timeline_content_badge(kind, context: nil)
    key = timeline_content_kind_key(kind, context:)
    { kind: key, label: t("admin.user_content.kinds.#{key}"), classes: TIMELINE_BADGE_CLASSES.fetch(key) }
  end

  def timeline_book_summary(books)
    return if books.empty?
    return books.first.title if books.one?

    t("admin.user_content.metadata.multiple_books", title: books.first.title, count: books.size - 1)
  end

  def timeline_photo_summary(count:, bytes:)
    unit = bytes >= 1.megabyte ? "MB" : "KB"
    divisor = unit == "MB" ? 1.megabyte : 1.kilobyte
    size = number_with_precision(bytes.to_f / divisor, precision: 2, strip_insignificant_zeros: true)
    t("jjaek_photos.admin_summary", count:, size: "#{size}#{unit}")
  end

  def timeline_source_summary(author:, content:)
    excerpt = truncate(content.to_s.squish, length: 140, omission: " [...]", escape: false).presence || "-"
    t("admin.user_content.metadata.source", author:, content: excerpt)
  end

  def my_content_history_metadata(record, source:, photo_summary:)
    metadata = []
    if record.is_a?(Jjaek)
      return [] if record.deleted?

      metadata << timeline_book_summary(record.attached_books.to_a)
      metadata << timeline_photo_summary(**photo_summary) if photo_summary
    end
    metadata << timeline_source_summary(**source) if source
    metadata.compact
  end

  def content_inventory_metadata(record)
    return [] unless record.is_a?(Jjaek) && !record.deleted?

    metadata = []
    book_count = record.attached_books.size
    metadata << t("content_inventory.metadata.books", count: book_count) if book_count.positive?
    metadata << record.group.name if record.group
    metadata << t("content_inventory.metadata.requote") if record.requote?
    metadata
  end

  def content_kind_badge_classes(kind)
    case kind.to_s
    when "general", "group_general" then "bg-sky-100 text-sky-800"
    when "requote" then "bg-violet-100 text-violet-800"
    when "comments" then "bg-amber-100 text-amber-900"
    else "bg-stone-100 text-stone-700"
    end
  end

  def content_status_badge_classes(status)
    case status.to_s
    when "active" then "bg-emerald-100 text-emerald-800"
    when "hidden" then "bg-red-100 text-red-800"
    else "bg-stone-200 text-stone-700"
    end
  end

  def content_status_label(status)
    t("content_statuses.#{status}")
  end

  def content_status_badge(status)
    content_tag :span, content_status_label(status),
                class: "rounded-full px-2 py-1 text-xs #{content_status_badge_classes(status)}"
  end
end
