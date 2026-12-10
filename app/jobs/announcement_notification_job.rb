class AnnouncementNotificationJob < ApplicationJob
  BATCH_SIZE = 100

  retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, wait: :polynomially_longer

  def perform(announcement_id = nil)
    announcements = Announcement.where(id: AnnouncementDelivery.select(:announcement_id))
    announcements = announcements.where(id: announcement_id) if announcement_id

    announcements.select(:id, :author_id).find_each(batch_size: BATCH_SIZE) do |announcement|
      loop do
        break unless deliver_batch(announcement)
      end
    end
  end

  private

  def deliver_batch(announcement)
    AnnouncementDelivery.transaction do
      deliveries = announcement.announcement_deliveries.order(:recipient_id).limit(BATCH_SIZE)
        .lock("FOR UPDATE SKIP LOCKED").to_a
      next false if deliveries.empty?

      # Serialize with account withdrawal and its inbox cleanup.
      recipients = User.active_accounts.where(id: deliveries.map(&:recipient_id))
        .order(:id).lock("FOR NO KEY UPDATE").ids
      Notification.insert_all(
        recipients.map do |recipient_id|
          {
            recipient_id:,
            actor_id: announcement.author_id,
            action: :announcement_published,
            notifiable_type: "Announcement",
            notifiable_id: announcement.id
          }
        end,
        unique_by: :index_notifications_on_announcement_recipient,
        returning: false
      )
      AnnouncementDelivery.where(id: deliveries.map(&:id)).delete_all
      true
    end
  end
end
