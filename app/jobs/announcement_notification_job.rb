class AnnouncementNotificationJob < ApplicationJob
  BATCH_SIZE = 100

  retry_on ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, wait: :polynomially_longer

  def perform(announcement_id = nil)
    announcements = Announcement.where(id: AnnouncementDelivery.select(:announcement_id))
    announcements = announcements.where(id: announcement_id) if announcement_id

    announcements.select(:id, :author_id).find_each(batch_size: BATCH_SIZE) do |announcement|
      deliver(announcement)
    end
  end

  private

  def deliver(announcement)
    loop do
      recipient_ids = deliver_batch(announcement)
      break unless recipient_ids

      User.where(id: recipient_ids).find_each { |recipient| Notification.broadcast_badge_to(recipient) }
    end
  end

  def deliver_batch(announcement)
    AnnouncementDelivery.transaction do
      deliveries = announcement.announcement_deliveries.order(:recipient_id).limit(BATCH_SIZE)
        .lock("FOR UPDATE SKIP LOCKED").to_a
      next if deliveries.empty?

      # Serialize with account withdrawal and its inbox cleanup.
      recipients = User.active_accounts.where(id: deliveries.map(&:recipient_id))
        .order(:id).lock("FOR NO KEY UPDATE").ids
      inserted = Notification.insert_all(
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
        returning: %w[recipient_id]
      )
      AnnouncementDelivery.where(id: deliveries.map(&:id)).delete_all
      inserted.rows.flatten
    end
  end
end
