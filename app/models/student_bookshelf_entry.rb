class StudentBookshelfEntry < ApplicationRecord
  class PlacementConflict < StandardError; end

  belongs_to :student
  belongs_to :book
  belongs_to :student_bookshelf
  belongs_to :student_book
  has_many :student_book_activities, dependent: :nullify
  attr_readonly :student_id, :book_id, :student_book_id

  scope :in_position_order, -> { order(position: :asc, id: :asc) }
  scope :with_reading_record, -> { includes(:book, student_book: :sticker_definitions) }
  scope :profile_sorted, ->(sort) {
    case sort
    when "manual"
      with_reading_record.in_position_order
    when "title"
      joins(:book).with_reading_record.order(books: { title: :asc }, id: :asc)
    when "author"
      joins(:book).with_reading_record.order(books: { authors_text: :asc }, id: :asc)
    when "status"
      joins(:student_book).with_reading_record.order(student_books: { status: :asc }, student_bookshelf_entries: { created_at: :desc, id: :asc })
    else
      with_reading_record.order(created_at: :desc, id: :desc)
    end
  }

  before_validation :prepare_placement, on: :create
  before_save :lock_new_placement, if: :new_record?, prepend: true
  after_create :record_addition

  validates :book_id, uniqueness: { scope: :student_id }
  validates :position, numericality: { only_integer: true, greater_than: 0 }
  validate :placement_matches_student_and_book

  def move_to_bookshelf!(target, expected_bookshelf_id:, before_entry_id: nil)
    student.with_lock("FOR NO KEY UPDATE") do
      reload
      raise PlacementConflict unless student_bookshelf_id.to_s == expected_bookshelf_id.to_s
      raise ActiveRecord::RecordNotFound unless target.student_id == student_id
      next if target.id == student_bookshelf_id && before_entry_id.blank?

      entries = target.student_bookshelf_entries.where.not(id: id).in_position_order.to_a
      insert_at = before_entry_id.present? ? entries.index { |entry| entry.id.to_s == before_entry_id.to_s } : entries.size
      raise PlacementConflict unless insert_at

      entries.insert(insert_at, self)
      entries.each_with_index { |entry, index| entry.update!(student_bookshelf: target, position: index + 1) }
    end
  end

  def self.reorder_within!(bookshelf:, ordered_ids:, previous_ids:)
    ids = placement_ids(ordered_ids)
    previous_ids = placement_ids(previous_ids)
    raise ActiveRecord::RecordInvalid, bookshelf unless ids && previous_ids

    bookshelf.student.with_lock("FOR NO KEY UPDATE") do
      entries = bookshelf.student_bookshelf_entries.in_position_order.index_by(&:id)
      raise PlacementConflict unless previous_ids == entries.keys
      raise ActiveRecord::RecordInvalid, bookshelf unless ids.sort == entries.keys.sort

      ids.each_with_index { |id, index| entries.fetch(id).update!(position: index + 1) }
    end
  end

  def self.bulk_move_to_bookshelf!(source:, target:, entry_ids:)
    raise ActiveRecord::RecordNotFound unless source.student_id == target.student_id

    source.student.with_lock("FOR NO KEY UPDATE") do
      entries = selected_entries(source, entry_ids)
      next 0 if source.id == target.id

      position = target.student_bookshelf_entries.maximum(:position).to_i
      entries.each_with_index { |entry, index| entry.update!(student_bookshelf: target, position: position + index + 1) }
      entries.size
    end
  end

  def self.bulk_remove!(source:, entry_ids:)
    source.student.with_lock("FOR NO KEY UPDATE") do
      selected_entries(source, entry_ids).each(&:destroy!).size
    end
  end

  def self.selected_entries(source, entry_ids)
    ids = placement_ids(entry_ids)
    raise PlacementConflict if ids.blank?

    entries = source.student_bookshelf_entries.where(id: ids).index_by(&:id)
    raise PlacementConflict unless entries.size == ids.size

    entries.values_at(*ids)
  end

  def self.placement_ids(values)
    return unless values.is_a?(Array) && values.all? { |id| id.to_s.match?(/\A[1-9][0-9]*\z/) }

    ids = values.map(&:to_i)
    ids if ids.uniq.size == ids.size
  end
  private_class_method :selected_entries, :placement_ids

  private

  def prepare_placement
    if student&.persisted?
      self.student_bookshelf = student.default_bookshelf if student_bookshelf_id.nil? && student_bookshelf.nil?
      if book_id && student_book_id.nil? && student_book.nil?
        self.student_book = student.student_books.find_or_initialize_by(book_id:)
      end
    end

    self.position ||= next_position if student_bookshelf&.persisted?
  end

  def placement_matches_student_and_book
    if student_bookshelf && student_bookshelf.student_id != student_id
      errors.add(:student_bookshelf, :invalid)
    end
    if student_book && (student_book.student_id != student_id || student_book.book_id != book_id)
      errors.add(:student_book, :invalid)
    end
  end

  def lock_new_placement
    Student.lock("FOR NO KEY UPDATE").find(student_id)
    if student_book&.new_record?
      reading_record = student.student_books.find_by(book_id:)
      self.student_book = reading_record if reading_record
    end
    self.position = next_position
  end

  def next_position
    self.class.where(student_bookshelf_id:).maximum(:position).to_i + 1
  end

  def record_addition
    student_book_activities.create!(student:, book:, action: :added_to_shelf)
  end
end
