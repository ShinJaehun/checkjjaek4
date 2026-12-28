module NotificationsHelper
  def notification_message(notification)
    if notification.classroom_private_content?
      return t("notifications.messages.classroom_private_content_unavailable") unless readable_classroom_notification_post(notification)

      sender = notification.sender
      actor_name = sender.is_a?(User) ? user_display_name(sender) : sender.name
      return t("notifications.messages.#{notification.action}", actor_name:)
    end

    return announcement_notification_message(notification) if notification.announcement_published?
    return moderation_notification_message(notification) if notification.moderation?
    return group_lifecycle_notification_message(notification) if notification.group_lifecycle?
    return classroom_lifecycle_notification_message(notification) if notification.classroom_lifecycle?
    return group_membership_notification_message(notification) if notification.group_membership_workflow?
    return t("notifications.messages.profile_jjaek_unavailable") if notification.profile_jjaek_created? && !readable_profile_jjaek_notification?(notification)
    return t("notifications.messages.requote_unavailable") if notification.requote_created? && !readable_requote_notification?(notification)
    return t("notifications.messages.comment_unavailable") if notification.comment_created? && !readable_comment_notification?(notification)

    if notification.requote_created? && notification.notifiable.group.present?
      requote = notification.notifiable
      message_key = requote.quoted_jjaek&.group_id == requote.group_id ? "group_inner_requote_created" : "group_requote_created"
      return t("notifications.messages.#{message_key}", actor_name: user_display_name(notification.actor), group_name: requote.group.name)
    end

    if notification.comment_created? && notification.notifiable&.jjaek&.group.present?
      return t(
        "notifications.messages.group_comment_created",
        actor_name: user_display_name(notification.actor),
        group_name: notification.notifiable.jjaek.group.name
      )
    end

    t("notifications.messages.#{notification.action}", actor_name: user_display_name(notification.actor))
  end

  def notification_target_path(notification)
    if notification.classroom_private_content?
      jjaek = readable_classroom_notification_post(notification)
      return notifications_path unless jjaek
      return classroom_jjaek_path(jjaek.classroom_id, jjaek) if notification.classroom_private_jjaek_created?

      return classroom_jjaek_path(jjaek.classroom_id, jjaek, comments: "1", anchor: dom_id(notification.notifiable))
    end

    return moderation_notification_target_path(notification) if notification.moderation?
    return group_lifecycle_notification_target_path(notification) if notification.group_lifecycle?
    return classroom_lifecycle_notification_target_path(notification) if notification.classroom_lifecycle?
    return group_membership_notification_target_path(notification) if notification.group_membership_workflow?

    case notification.action
    when "announcement_published"
      readable_announcement_notification?(notification) ? announcement_path(notification.notifiable) : announcements_path
    when "book_friendship_requested"
      account_relationships_path(tab: "received_book_friend_requests", anchor: "received-book-friend-requests")
    when "book_friendship_accepted"
      user_path(notification.actor)
    when "profile_jjaek_created"
      notification.notifiable && notification_policy_allows?(notification.notifiable, :show?) ? jjaek_path(notification.notifiable, return_to: notifications_path) : root_path
    when "requote_created"
      readable_requote_notification?(notification) ? jjaek_path(notification.notifiable, return_to: notifications_path) : root_path
    when "comment_created"
      readable_comment_notification?(notification) ? jjaek_path(notification.notifiable.jjaek, return_to: notifications_path) : root_path
    else
      root_path
    end
  end

  def system_announcement_logo_visible?(notification)
    notification.announcement_published? &&
      readable_announcement_notification?(notification) &&
      notification.notifiable.group_id.nil?
  end

  def notification_actor_visible?(notification)
    return false unless notification.sender.present? && notification.show_actor_avatar?
    return readable_classroom_notification_post(notification).present? if notification.classroom_private_content?
    return readable_requote_notification?(notification) if notification.requote_created?
    return readable_comment_notification?(notification) if notification.comment_created?
    return readable_profile_jjaek_notification?(notification) if notification.profile_jjaek_created?

    true
  end

  private

  def readable_classroom_notification_post(notification)
    jjaek = if notification.classroom_private_comment_created?
      notification.notifiable&.classroom_jjaek
    else
      notification.notifiable unless notification.notifiable&.deleted?
    end
    jjaek if jjaek&.private_post? && notification_policy_allows?(jjaek, :show?)
  end

  def classroom_lifecycle_notification_message(notification)
    event = notification.notifiable
    return t("classrooms.notifications.unavailable") unless event &&
      (event.teacher_id == current_user.id || notification_policy_allows?(event.classroom, :admin_show?))

    t("classrooms.notifications.#{event.event_type}", name: event.classroom.name, reason: event.detail_label)
  end

  def classroom_lifecycle_notification_target_path(notification)
    classroom = notification.notifiable&.classroom
    if classroom
      return admin_classroom_path(classroom) if notification_policy_allows?(classroom, :admin_show?)
      return classroom_path(classroom) if notification_policy_allows?(classroom, :show?)
    end

    policy(Classroom).index? ? classrooms_path : root_path
  end

  def notification_policy_allows?(record, query)
    return policy(record).public_send(query) unless @notification_policy_results

    key = [ record.class.name, record.id, query ]
    @notification_policy_results.fetch(key) do
      @notification_policy_results[key] = policy(record).public_send(query)
    end
  end

  def readable_announcement_notification?(notification)
    announcement = notification.notifiable
    announcement && notification_policy_allows?(announcement, :show?)
  end

  def announcement_notification_message(notification)
    return t("announcements.notification.unavailable") unless readable_announcement_notification?(notification)

    announcement = notification.notifiable
    sender = announcement.group&.name || t("users.platform_operator_name")
    t("announcements.notification.published", sender:, title: announcement.title)
  end

  def notification_membership_group(action)
    group_id = action.membership_group_id
    if @notification_membership_groups_by_id&.key?(group_id)
      @notification_membership_groups_by_id.fetch(group_id)
    else
      Group.find_by(id: group_id)
    end
  end

  def readable_requote_notification?(notification)
    requote = notification.notifiable
    requote.is_a?(Jjaek) && notification_policy_allows?(requote, :visible_content?)
  end

  def readable_profile_jjaek_notification?(notification)
    jjaek = notification.notifiable
    jjaek.is_a?(Jjaek) && notification_policy_allows?(jjaek, :show?)
  end

  def readable_comment_notification?(notification)
    jjaek = notification.notifiable&.jjaek
    jjaek.present? && notification_policy_allows?(jjaek, :visible_content?)
  end

  def group_membership_notification_message(notification)
    event = notification.notifiable
    return t("notifications.membership.unavailable") unless event

    group_name = event.group&.name || t("notifications.membership.group_fallback")
    options = { group_name: }
    if notification.action.in?(%w[
      group_membership_requested_to_join group_membership_join_request_cancelled
      group_membership_invited
      group_membership_invitation_accepted group_membership_invitation_declined
      group_membership_invitation_revoked
    ])
      options[:actor_name] = user_display_name(notification.actor)
    end
    t("notifications.messages.#{notification.action}", **options)
  end

  def group_membership_notification_target_path(notification)
    group = notification.notifiable&.group
    return groups_path unless group

    return groups_path if notification.group_membership_invited? ||
                          notification.group_membership_invitation_revoked? ||
                          notification.group_membership_removed?

    if notification.group_membership_join_request_cancelled?
      return notification_policy_allows?(group, :view_members?) ? group_members_path(group) : groups_path
    end

    if notification.group_membership_requested_to_join?
      current_admin = group.group_admin?(current_user)
      can_view_members = notification_policy_allows?(group, :view_members?)
      return group_members_path(group) if current_admin && can_view_members
      return groups_path
    end

    if notification.group_membership_invitation_accepted? ||
       notification.group_membership_invitation_declined?
      can_view_members = notification_policy_allows?(group, :view_members?)
      return group_members_path(group) if can_view_members
    end

    readable_group_path_or_fallback(group)
  end

  def group_lifecycle_notification_message(notification)
    event = notification.notifiable
    return t("notifications.lifecycle.unavailable") unless event

    group_name = event.group&.name || t("notifications.lifecycle.group_fallback")
    reason = event.detail if notification.group_opening_rejected? || notification.group_reactivation_rejected?
    t("notifications.messages.#{notification.action}", group_name:, reason:)
  end

  def group_lifecycle_notification_target_path(notification)
    group = notification.notifiable&.group
    return groups_path unless group

    if notification.group_opening_requested? || notification.group_reactivation_requested? ||
       notification.group_opening_cancelled? || notification.group_reactivation_withdrawn?
      notification_policy_allows?(group, :view_admin_details?) ? admin_group_path(group) : groups_path
    else
      readable_group_path_or_fallback(group)
    end
  end

  def moderation_notification_message(notification)
    action = notification.notifiable
    return t("notifications.moderation.unavailable") unless action

    authority = moderation_notification_authority(action)
    options = {
      authority: t("notifications.authorities.#{authority}"),
      reason: moderation_notification_reason(action)
    }
    options[:group_name] = action.target&.name || t("notifications.moderation.group_fallback") if action.target_type == "Group"
    if action.target_type.in?(%w[GroupMembership GroupMemberBan])
      options[:group_name] = notification_membership_group(action)&.name || t("notifications.moderation.group_fallback")
    end

    t("notifications.messages.#{notification.action}", **options)
  end

  def moderation_notification_authority(action)
    return "group" if action.target_type.in?(%w[GroupMembership GroupMemberBan])

    action.group_authority? ? "group" : "platform"
  end

  def moderation_notification_reason(action)
    case action.target_type
    when "User"
      User.suspension_reason_label(action.public_reason)
    when "Group"
      Group.suspension_reason_label(action.public_reason)
    when "GroupMembership", "GroupMemberBan"
      action.public_reason
    when "Jjaek", "Comment"
      action.action_type_hide? ? jjaek_hide_reason_label(action.public_reason) : action.public_reason
    end
  end

  def moderation_notification_target_path(notification)
    action = notification.notifiable
    return user_path(current_user) unless action

    if action.target_type == "GroupMemberBan"
      return groups_path if notification.group_member_banned?

      return readable_group_path_or_fallback(notification_membership_group(action))
    end

    case action.target_type
    when "User"
      user_path(current_user)
    when "Group"
      readable_group_path_or_fallback(action.target)
    when "GroupMembership"
      readable_group_path_or_fallback(notification_membership_group(action))
    when "Jjaek"
      readable_jjaek_path_or_fallback(action.target)
    when "Comment"
      target = action.target
      readable_jjaek_path_or_fallback(target&.jjaek, comment: target)
    else
      user_path(current_user)
    end
  end

  def readable_group_path_or_fallback(group)
    group && notification_policy_allows?(group, :show?) ? group_path(group) : groups_path
  end

  def readable_jjaek_path_or_fallback(jjaek, comment: nil)
    return user_path(current_user) unless jjaek
    if notification_policy_allows?(jjaek, :show?)
      return jjaek_path(jjaek, return_to: notifications_path, anchor: (dom_id(comment) if comment))
    end

    group = jjaek.group
    return user_path(current_user) unless group

    notification_policy_allows?(group, :show?) ? group_path(group) : groups_path
  end
end
