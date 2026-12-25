class StudentBookshelf < ApplicationRecord
  class InvalidOrder < StandardError; end

  DEFAULT_NAME = Bookshelf::DEFAULT_NAME
  MAX_PER_STUDENT = 10
  COLOR_KEYS = Bookshelf::COLOR_KEYS

  belongs_to :student
  has_many :student_bookshelf_entries, dependent: :restrict_with_error
  attr_readonly :student_id

  scope :default_first, -> { order(position: :asc, id: :asc) }

  before_validation :assign_initial_position, on: :create
  before_create :check_capacity_under_lock
  before_destroy :prepare_removal, prepend: true

  validates :name, presence: true, uniqueness: { scope: :student_id }
  validates :color_key, inclusion: { in: COLOR_KEYS }
  validates :is_default, uniqueness: { scope: :student_id }, if: :is_default?
  validates :position, numericality: { only_integer: true, equal_to: 0 }, if: :is_default?
  validates :position, numericality: { only_integer: true, greater_than: 0 }, unless: :is_default?
  validate :default_bookshelf_attributes
  validate :default_flag_is_fixed, on: :update
  validate :within_capacity, on: :create

  def self.reorder_for!(student:, ordered_ids:, previous_ids:)
    raise InvalidOrder unless ordered_ids.is_a?(Array) && previous_ids.is_a?(Array)

    ids = ordered_ids.map(&:to_s)
    student.with_lock("FOR NO KEY UPDATE") do
      shelves = student.student_bookshelves.where(is_default: false).default_first.index_by { |shelf| shelf.id.to_s }
      raise InvalidOrder unless ids.sort == shelves.keys.sort
      next if ids == shelves.keys
      raise InvalidOrder unless previous_ids.map(&:to_s) == shelves.keys

      ids.each_with_index { |id, index| shelves.fetch(id).update!(position: index + 1) }
    end
  end

  private

  def default_bookshelf_attributes
    if is_default?
      errors.add(:name, :invalid) unless name == DEFAULT_NAME
      errors.add(:color_key, :invalid) unless color_key == "stone"
    elsif name == DEFAULT_NAME
      errors.add(:name, :invalid)
    end
  end

  def default_flag_is_fixed
    errors.add(:is_default, :invalid) if will_save_change_to_is_default?
  end

  def assign_initial_position
    return if position.present?

    self.position = is_default? ? 0 : next_position
  end

  def next_position
    self.class.where(student_id:).maximum(:position).to_i + 1
  end

  def within_capacity
    return if student_id.nil? || self.class.where(student_id:).count < MAX_PER_STUDENT

    errors.add(:base, :too_many_bookshelves, count: MAX_PER_STUDENT)
  end

  def check_capacity_under_lock
    lock_student
    within_capacity
    raise ActiveRecord::RecordInvalid, self if errors.any?

    self.position = next_position unless is_default?
  end

  def prepare_removal
    if is_default_in_database
      errors.add(:base, :restrict_dependent_destroy, record: DEFAULT_NAME)
      throw :abort
    end

    lock_student
  end

  def lock_student
    Student.lock("FOR NO KEY UPDATE").find(student_id)
  end
end
