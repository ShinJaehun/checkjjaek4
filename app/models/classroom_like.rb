class ClassroomLike < ApplicationRecord
  include ClassroomContentActor

  belongs_to :classroom_jjaek, inverse_of: :likes
  delegate :classroom, to: :classroom_jjaek, allow_nil: true
  attr_readonly :classroom_jjaek_id

  validate :parent_is_not_deleted, on: :create

  private

  def parent_is_not_deleted
    errors.add(:classroom_jjaek, :invalid) if classroom_jjaek&.deleted?
  end
end
