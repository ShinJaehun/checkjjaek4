module Notifications
  module EventDelivery
    def self.deliver_to(notifiable:, notification_action:, recipient_id:, active_accounts_only: false)
      recipient = User.find_by(id: recipient_id)
      return unless recipient

      attributes = { recipient:, actor: notifiable.actor, action: notification_action, notifiable: }
      if active_accounts_only
        Notification.notify_once_for_active_accounts(**attributes)
      else
        Notification.notify_once(**attributes)
      end
    rescue ActiveRecord::RecordNotUnique
      raise unless Notification.exists?(
        recipient_id:,
        actor_id: notifiable.actor_id,
        action: notification_action,
        notifiable:
      )
    end
  end
end
