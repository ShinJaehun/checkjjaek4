class Student < ApplicationRecord
  MAX_STUDENT_NUMBER = 2_147_483_647
  AVATAR_KEYS = (1..32).map { |number| format("user_profile_%02d", number) }.freeze

  belongs_to :classroom, inverse_of: :students
  encrypts :student_pin

  before_validation :assign_initial_pin, on: :create
  before_update :invalidate_authentication, if: :authentication_changed?

  normalizes :name, with: ->(name) { name.strip }

  scope :active, -> { where(active: true) }
  scope :inactive, -> { where(active: false) }
  scope :in_roster_order, -> { order(:student_number, :name, :id) }

  validates :student_pin, format: { with: /\A[0-9]{4}\z/ }
  validates :name, presence: true, length: { maximum: 30 }
  validates :student_number, presence: true,
            numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_STUDENT_NUMBER }
  validates :student_number, uniqueness: { scope: :classroom_id, conditions: -> { active } }, if: :active?
  validates :avatar_key, inclusion: { in: AVATAR_KEYS }
  validate :classroom_cannot_change, on: :update

  def self.generate_pin
    format("%04d", SecureRandom.random_number(10_000))
  end

  def authenticates_pin?(candidate)
    candidate.is_a?(String) && candidate.match?(/\A[0-9]{4}\z/) &&
      ActiveSupport::SecurityUtils.secure_compare(student_pin, candidate)
  end

  # Called under the classroom and student locks. An explicit replacement also
  # revokes sessions when the chosen PIN equals the existing PIN.
  def replace_pin!(pin)
    transaction do
      self.student_pin = pin
      unless will_save_change_to_student_pin?
        self.session_version += 1
        StudentLoginAttempt.where(student_id: id).delete_all
      end
      save!
    end
  end

  def inactive?
    !active?
  end

  private

  def assign_initial_pin
    self.student_pin = self.class.generate_pin if student_pin.nil?
  end

  def authentication_changed?
    will_save_change_to_student_pin? || (will_save_change_to_active? && inactive?)
  end

  def invalidate_authentication
    self.session_version += 1
    StudentLoginAttempt.where(student_id: id).delete_all if will_save_change_to_student_pin?
  end

  def classroom_cannot_change
    errors.add(:classroom, :invalid) if will_save_change_to_classroom_id?
  end
end
