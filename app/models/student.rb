class Student < ApplicationRecord
  MAX_STUDENT_NUMBER = 2_147_483_647
  AVATAR_KEYS = (1..32).map { |number| format("user_profile_%02d", number) }.freeze

  belongs_to :classroom, inverse_of: :students

  normalizes :name, with: ->(name) { name.strip }

  scope :active, -> { where(active: true) }
  scope :inactive, -> { where(active: false) }
  scope :in_roster_order, -> { order(:student_number, :name, :id) }

  validates :name, presence: true, length: { maximum: 30 }
  validates :student_number, presence: true,
            numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_STUDENT_NUMBER }
  validates :student_number, uniqueness: { scope: :classroom_id, conditions: -> { active } }, if: :active?
  validates :avatar_key, inclusion: { in: AVATAR_KEYS }
  validate :classroom_cannot_change, on: :update

  def inactive?
    !active?
  end

  private

  def classroom_cannot_change
    errors.add(:classroom, :invalid) if will_save_change_to_classroom_id?
  end
end
