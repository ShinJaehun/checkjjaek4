class ClassroomComment < ApplicationRecord
  include ClassroomContentActor

  MODERATION_HIDE_REASONS = ClassroomJjaek::MODERATION_HIDE_REASONS

  belongs_to :classroom_jjaek, inverse_of: :comments
  has_many :moderation_actions, as: :target
  delegate :classroom, to: :classroom_jjaek, allow_nil: true
  attr_readonly :classroom_jjaek_id

  normalizes :content, with: ->(content) { content.gsub(/\r\n?/, "\n") }
  validates :content, presence: true, length: { maximum: 200 }
  validate :parent_is_not_deleted, on: :create

  before_update :advance_edit_version, if: :will_save_change_to_content?

  def hidden?
    hidden_at.present?
  end

  private

  def parent_is_not_deleted
    errors.add(:classroom_jjaek, :invalid) if classroom_jjaek&.deleted?
  end

  def advance_edit_version
    self.edit_version = edit_version_in_database + 1
  end
end
