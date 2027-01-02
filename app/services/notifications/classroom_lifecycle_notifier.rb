module Notifications
  class ClassroomLifecycleNotifier
    TRANSFER_ACTIONS = {
      "teacher_transfer_requested" => "classroom_transfer_requested",
      "teacher_transferred" => "classroom_transfer_completed",
      "teacher_transfer_rejected" => "classroom_transfer_rejected",
      "teacher_transfer_cancelled" => "classroom_transfer_cancelled",
      "teacher_transfer_auto_cancelled" => "classroom_transfer_auto_cancelled"
    }.freeze

    def self.schedule(event:)
      action = TRANSFER_ACTIONS.fetch(event.event_type) { "classroom_#{event.event_type}" }
      actor = notification_actor(event)
      recipient_ids = recipients(event).uniq - [ actor&.id ]
      return if recipient_ids.empty?

      ActiveRecord.after_all_transactions_commit do
        recipient_ids.each do |recipient_id|
          begin
            recipient = User.find_by(id: recipient_id)
            next unless recipient

            User.with_relationship_locks(*[ actor, recipient ].compact) do
              next unless recipient.active_account?
              if event.operation_restoration_requested?
                next unless recipient.global_admin? && recipient.moderation_status == :active
              end

              EventDelivery.deliver_to(notifiable: event, notification_action: action, recipient_id:, actor:)
            end
          rescue StandardError => error
            Rails.logger.error(
              "Classroom lifecycle notification delivery failed event_id=#{event.id} recipient_id=#{recipient_id} error=#{error.class}"
            )
          end
        end
      end
    end

    def self.notification_actor(event)
      return if event.teacher_transfer_auto_cancelled?

      event.teacher_transferred? ? event.transfer_request&.processed_by : event.actor
    end
    private_class_method :notification_actor

    def self.recipients(event)
      case event.event_type
      when "teacher_transfer_requested", "teacher_transfer_cancelled"
        [ event.transfer_request.target_teacher_id ]
      when "teacher_transferred"
        request = event.transfer_request
        return [] unless request

        request.authority_platform? ? [ request.requester_id, event.previous_teacher_id ] : [ request.requester_id ]
      when "teacher_transfer_rejected"
        [ event.transfer_request.requester_id ]
      when "teacher_transfer_auto_cancelled"
        request = event.transfer_request
        [ request.requester_id, request.target_teacher_id ]
      when "operation_restoration_requested"
        active_admin_ids
      when "opening_requested", "opening_cancelled", "operations_closed"
        active_admin_ids + [ event.teacher_id ]
      else
        [ event.teacher_id ]
      end
    end
    private_class_method :recipients

    def self.active_admin_ids
      User.active_accounts.where(global_admin: true, suspended_at: nil).ids
    end
    private_class_method :active_admin_ids
  end
end
