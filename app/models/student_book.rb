class StudentBook < ApplicationRecord
  enum :status, { wish: 0, reading: 1, finished: 2 }, validate: { allow_nil: true }

  belongs_to :student
  belongs_to :book
  has_one :student_bookshelf_entry
  has_many :student_book_stickers, dependent: :destroy
  has_many :sticker_definitions, through: :student_book_stickers
  attr_readonly :student_id, :book_id

  validates :book_id, uniqueness: { scope: :student_id }
end
