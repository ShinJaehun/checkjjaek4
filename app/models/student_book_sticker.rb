class StudentBookSticker < ApplicationRecord
  belongs_to :student_book
  belongs_to :sticker_definition

  validates :sticker_definition_id, uniqueness: { scope: :student_book_id }
end
