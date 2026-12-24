class ClassroomJjaekBook < ApplicationRecord
  belongs_to :classroom_jjaek, inverse_of: :classroom_jjaek_books
  belongs_to :book

  validates :book_id, uniqueness: { scope: :classroom_jjaek_id }
  validates :position, uniqueness: { scope: :classroom_jjaek_id },
            inclusion: { in: 0...ClassroomJjaek::MAX_ATTACHED_BOOKS }
end
