module Notifications
  class ClassroomLifecycleNotifier
    def self.schedule(event:)
      action = "classroom_#{event.event_type}"
      recipient_ids = recipients(event).uniq - [ event.actor_id ]
      return if recipient_ids.empty?

      ActiveRecord.after_all_transactions_commit do
        recipient_ids.each do |recipient_id|
          begin
            recipient = User.find_by(id: recipient_id)
            next unless recipient

            if event.actor
              User.with_relationship_locks(event.actor, recipient) do
                EventDelivery.deliver_to(notifiable: event, notification_action: action, recipient_id:) if recipient.active_account?
              end
            else
              recipient.with_lock("FOR NO KEY UPDATE") do
                EventDelivery.deliver_to(notifiable: event, notification_action: action, recipient_id:) if recipient.active_account?
              end
            end
          rescue StandardError => error
            Rails.logger.error(
              "Classroom lifecycle notification delivery failed event_id=#{event.id} recipient_id=#{recipient_id} error=#{error.class}"
            )
          end
        end
      end
    end

    def self.recipients(event)
      if event.opening_requested? || event.opening_cancelled? || event.operations_closed?
        admin_ids = User.where(global_admin: true, withdrawn_at: nil, suspended_at: nil).ids
        admin_ids + [ event.teacher_id ]
      else
        [ event.teacher_id ]
      end
    end
    private_class_method :recipients
  end
end
