module Notifications
  class ModerationNotifier
    ACTIONS = {
      [ "User", "suspend" ] => :user_account_suspended,
      [ "User", "restore" ] => :user_account_restored,
      [ "Group", "suspend_group_operation" ] => :group_operation_suspended,
      [ "Group", "restore_group_operation" ] => :group_operation_restored,
      [ "GroupMembership", "suspend_activity" ] => :group_member_activity_suspended,
      [ "GroupMembership", "restore_activity" ] => :group_member_activity_restored,
      [ "GroupMemberBan", "ban_from_group" ] => :group_member_banned,
      [ "GroupMemberBan", "unban_from_group" ] => :group_member_unbanned,
      [ "Jjaek", "hide" ] => :jjaek_hidden,
      [ "Jjaek", "restore" ] => :jjaek_restored,
      [ "Comment", "hide" ] => :comment_hidden,
      [ "Comment", "restore" ] => :comment_restored,
      [ "ClassroomJjaek", "hide" ] => :classroom_jjaek_hidden,
      [ "ClassroomJjaek", "restore" ] => :classroom_jjaek_restored,
      [ "ClassroomComment", "hide" ] => :classroom_comment_hidden,
      [ "ClassroomComment", "restore" ] => :classroom_comment_restored
    }.freeze

    def self.schedule(moderation_action:, recipient_ids:, recipient_class: User)
      recipient_ids = recipient_ids.uniq
      recipient_ids -= [ moderation_action.actor_id ] if recipient_class == User
      return if recipient_ids.empty?

      ActiveRecord.after_all_transactions_commit do
        recipient_ids.each do |recipient_id|
          begin
            notification_action = ACTIONS.fetch([ moderation_action.target_type, moderation_action.action_type ])
            EventDelivery.deliver_to(notifiable: moderation_action, notification_action:, recipient_id:, recipient_class:)
          rescue StandardError => error
            Rails.logger.error(
              "Moderation notification delivery failed " \
              "moderation_action_id=#{moderation_action.id} " \
              "notification_action=#{notification_action || moderation_action.action_type} " \
              "recipient_id=#{recipient_id} recipient_class=#{recipient_class} error=#{error.class}"
            )
          end
        end
      end
    end
  end
end
