class StudentBookActivity < ApplicationRecord
  enum :action, {
    added_to_shelf: "added_to_shelf",
    status_changed: "status_changed",
    status_cleared: "status_cleared",
    sticker_added: "sticker_added",
    sticker_removed: "sticker_removed",
    bookshelf_entry_updated: "bookshelf_entry_updated"
  }, validate: true

  belongs_to :student
  belongs_to :book
  belongs_to :student_bookshelf_entry, optional: true
  attr_readonly :student_id, :book_id

  scope :recent, -> { order(created_at: :desc, id: :desc) }

  validate :metadata_is_an_object
  validate :placement_matches_student_and_book

  # Call from the transaction that saves the reading state and sticker changes.
  def self.record_reading_change!(entry, previous_status:, previous_sticker_definition_ids:)
    record = entry.student_book
    current_ids = record.sticker_definition_ids.sort
    previous_ids = Array(previous_sticker_definition_ids).map(&:to_i).sort
    added_ids = current_ids - previous_ids
    removed_ids = previous_ids - current_ids
    return if record.status == previous_status && added_ids.empty? && removed_ids.empty?

    stickers = StickerDefinition.where(id: added_ids + removed_ids).index_by(&:id)
    entry.student_book_activities.create!(
      student: entry.student,
      book: entry.book,
      action: :bookshelf_entry_updated,
      metadata: {
        from_status: previous_status,
        to_status: record.status,
        added_sticker_definition_ids: added_ids,
        added_sticker_names: added_ids.map { |id| stickers.fetch(id).name },
        removed_sticker_definition_ids: removed_ids,
        removed_sticker_names: removed_ids.map { |id| stickers.fetch(id).name }
      }
    )
  end

  private

  def metadata_is_an_object
    errors.add(:metadata, :invalid) unless metadata.is_a?(Hash)
  end

  def placement_matches_student_and_book
    entry = student_bookshelf_entry
    return unless student_bookshelf_entry_id || entry
    return if entry && entry.student_id == student_id && entry.book_id == book_id

    errors.add(:student_bookshelf_entry, :invalid)
  end
end
