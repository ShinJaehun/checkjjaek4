module Admin
  module ContentHelper
    include ContentPresentationHelper

    alias_method :admin_content_kind_key, :timeline_content_kind_key
    alias_method :admin_content_badge, :timeline_content_badge

    def admin_content_kind_label(kind, context: nil)
      admin_content_badge(kind, context:).fetch(:label)
    end

    def admin_content_sources(records)
      source_ids = records.filter_map do |record|
        next if record.is_a?(Jjaek) && record.deleted?

        record.is_a?(Comment) ? record.jjaek_id : record.quoted_jjaek_id
      end.uniq
      return {} if source_ids.empty?

      JjaekPolicy::AdminInventoryScope.new(current_user, Jjaek).resolve
        .where(id: source_ids, deleted_at: nil).includes(:user).index_by(&:id)
    end

    def admin_content_photo_summaries(records)
      return {} unless current_user&.global_admin?

      ids = records.grep(Jjaek).reject(&:deleted?).map(&:id).uniq
      return {} if ids.empty?

      ActiveStorage::Attachment.joins(:blob)
        .where(record_type: "Jjaek", name: "photos", record_id: ids)
        .group(:record_id)
        .pluck(:record_id, Arel.sql("COUNT(*)"), Arel.sql("SUM(active_storage_blobs.byte_size)"))
        .to_h { |id, count, bytes| [ id, { count:, bytes: } ] }
    end

    def admin_content_metadata(record, sources:, photo_summaries: {})
      return [] if record.is_a?(Jjaek) && record.deleted?

      metadata = []
      if record.is_a?(Jjaek)
        book_summary = timeline_book_summary(record.attached_books.to_a)
        metadata << book_summary if book_summary
        photos = photo_summaries[record.id]
        metadata << timeline_photo_summary(**photos) if photos
      end
      source_id = record.is_a?(Comment) ? record.jjaek_id : record.quoted_jjaek_id
      if (source = sources[source_id])
        metadata << timeline_source_summary(author: source.user.name, content: source.content)
      end
      metadata
    end

    def admin_content_status_label(status)
      content_status_label(status)
    end

    def admin_content_status_badge_classes(status)
      content_status_badge_classes(status)
    end

    def admin_content_status(record, record_type:)
      return :deleted if record_type == "Jjaek" && record.deleted?
      return :hidden if record.hidden?

      :active
    end

    def admin_content_body(record, record_type:)
      return "-" if record_type == "Jjaek" && record.deleted?

      truncate(record.content.to_s, length: 140, omission: " [...]").presence || "-"
    end

    def admin_content_direct_link(record, root:, label: t("admin.user_content.actions.direct"))
      navigation_params = jjaek_navigation_params
      navigation_params = navigation_params.merge(anchor: dom_id(record)) if record != root

      link_to label, jjaek_path(root, navigation_params),
              class: "ui-button ui-button-secondary"
    end
  end
end
