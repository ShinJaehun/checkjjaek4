class Comment < ApplicationRecord
  MODERATION_HIDE_REASONS = Jjaek::MODERATION_HIDE_REASONS

  belongs_to :jjaek
  belongs_to :user
  has_many :moderation_actions, as: :target

  normalizes :content, with: ->(content) { content.gsub(/\r\n?/, "\n") }

  validates :content, presence: true, length: { maximum: 200 }

  before_update :advance_edit_version, if: :will_save_change_to_content?

  scope :visible, -> { where(hidden_at: nil) }

  def hidden?
    hidden_at.present?
  end

  def current_hide_action
    ModerationAction.current_hide_for(self)
  end

  def with_moderation_lock(&block)
    group = jjaek.group
    if group
      group.with_lock { with_lock(&block) }
    else
      with_lock(&block)
    end
  end

  private

  def advance_edit_version
    self.edit_version = edit_version_in_database + 1
  end
end
