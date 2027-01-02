module Notifications
  module EventDelivery
    def self.deliver_to(notifiable:, notification_action:, recipient_id:, recipient_class: User, active_accounts_only: false,
                        actor: notifiable.actor)
      recipient = recipient_class.find_by(id: recipient_id)
      return unless recipient

      attributes = { recipient:, actor:, action: notification_action, notifiable: }
      if active_accounts_only
        Notification.notify_once_for_active_accounts(**attributes)
      else
        Notification.notify_once(**attributes)
      end
    rescue ActiveRecord::RecordNotUnique
      recipient_key = recipient_class == Student ? :recipient_student_id : :recipient_id
      raise unless Notification.where(recipient_key => recipient_id).exists?(
        actor_id: actor&.id,
        action: notification_action,
        notifiable:
      )
    end
  end
end
