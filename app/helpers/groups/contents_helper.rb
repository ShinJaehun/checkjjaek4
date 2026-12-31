module Groups
  module ContentsHelper
    include ContentPresentationHelper

    def group_content_status(record)
      return :deleted if record.is_a?(Jjaek) && record.deleted?
      return :hidden if record.hidden?

      :active
    end

    def group_content_excerpt(record)
      return t("content_inventory.deleted") if group_content_status(record) == :deleted

      truncate(record.content.to_s, length: 140, omission: " [...]").presence || "-"
    end

    def group_content_hidden_title(record, hide)
      return jjaek_hidden_title(hide) unless record.is_a?(Comment)
      return t("content_statuses.hidden") unless hide

      t("comments.moderation.hidden_by_#{hide.moderation_authority}")
    end
  end
end
