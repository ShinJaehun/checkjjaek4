module Notifications
  class GroupAdminTransferNotifier
    ACTIONS = {
      "requested" => :group_admin_transfer_requested,
      "accepted" => :group_admin_transfer_completed,
      "rejected" => :group_admin_transfer_rejected,
      "cancelled" => :group_admin_transfer_cancelled,
      "automatically_cancelled" => :group_admin_transfer_auto_cancelled
    }.freeze

    def self.schedule(event:)
      notification_action = ACTIONS.fetch(event.event_type)
      request = event.admin_transfer_request
      recipient_ids = case event.event_type
      when "requested", "cancelled" then [ request.target_id ]
      when "accepted", "rejected" then [ request.requester_id ]
      when "automatically_cancelled" then [ request.requester_id, request.target_id ]
      end
      recipient_ids = recipient_ids.uniq - [ event.actor_id ]
      return if recipient_ids.empty?

      actor = event.actor unless event.automatically_cancelled?
      ActiveRecord.after_all_transactions_commit do
        recipient_ids.each do |recipient_id|
          begin
            EventDelivery.deliver_to(notifiable: event, notification_action:, recipient_id:, actor:)
          rescue StandardError => error
            Rails.logger.error(
              "Group admin transfer notification delivery failed event_id=#{event.id} recipient_id=#{recipient_id} error=#{error.class}"
            )
          end
        end
      end
    end
  end
end
