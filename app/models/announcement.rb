class Announcement < ApplicationRecord
  belongs_to :author, class_name: "User"
  belongs_to :group, optional: true
  has_many :announcement_deliveries, dependent: :delete_all

  attr_readonly :author_id, :group_id

  validates :title, presence: true, length: { maximum: 200 }
  validates :body, presence: true
  validate :valid_publication_transition

  scope :published, -> { where.not(published_at: nil).where(withdrawn_at: nil) }
  scope :recently_published, -> { order(published_at: :desc, id: :desc) }

  before_update :advance_edit_version
  after_update :snapshot_notification_recipients, if: :saved_change_to_published_at?
  after_update_commit :enqueue_notifications, if: :saved_change_to_published_at?

  def draft?
    published_at.nil?
  end

  def published?
    published_at.present? && !withdrawn?
  end

  def withdrawn?
    withdrawn_at.present?
  end

  def status
    return :withdrawn if withdrawn?
    return :published if published?

    :draft
  end

  def publish!
    with_lock { update!(published_at: Time.current) if draft? }
  end

  def withdraw!
    with_lock { update!(withdrawn_at: Time.current) if published? }
  end

  private

  def advance_edit_version
    self.edit_version = edit_version_in_database + 1 if will_save_change_to_title? || will_save_change_to_body?
  end

  def valid_publication_transition
    if will_save_change_to_published_at? &&
        (new_record? || published_at_in_database.present? || draft? || withdrawn?)
      errors.add(:published_at, :invalid)
    end
    if will_save_change_to_withdrawn_at? &&
        (published_at_in_database.nil? || withdrawn_at_in_database.present? || !withdrawn?)
      errors.add(:withdrawn_at, :invalid)
    end
  end

  def snapshot_notification_recipients
    recipients = if group_id
      User.active_accounts.where(id: GroupMembership.active.where(group_id:).select(:user_id))
    else
      User.active_accounts.where(suspended_at: nil)
    end
    AnnouncementDelivery.snapshot!(self, recipients)
  end

  def enqueue_notifications
    AnnouncementNotificationJob.perform_later(id)
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError => error
    # The recurring job can recover the pending audience from the primary database.
    Rails.logger.error("Announcement notification enqueue failed announcement_id=#{id} error=#{error.class}")
  end
end
