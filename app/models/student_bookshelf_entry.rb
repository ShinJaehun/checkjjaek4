class StudentBookshelfEntry < ApplicationRecord
  belongs_to :student
  belongs_to :book
  belongs_to :student_bookshelf
  belongs_to :student_book
  has_many :student_book_activities, dependent: :nullify
  attr_readonly :student_id, :book_id, :student_book_id

  scope :in_position_order, -> { order(position: :asc, id: :asc) }

  before_validation :prepare_placement, on: :create
  before_save :lock_new_placement, if: :new_record?, prepend: true
  after_create :record_addition

  validates :book_id, uniqueness: { scope: :student_id }
  validates :position, numericality: { only_integer: true, greater_than: 0 }
  validate :placement_matches_student_and_book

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
