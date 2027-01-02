module NotificationsHelper
  def notification_target_path(notification)
    if notification.classroom_private_content?
      jjaek = readable_classroom_notification_post(notification)
      return notifications_path unless jjaek
      return classroom_jjaek_path(jjaek.classroom_id, jjaek) if notification.classroom_private_jjaek_created?

      return classroom_jjaek_path(jjaek.classroom_id, jjaek, comments: "1", anchor: dom_id(notification.notifiable))
    end

    return classroom_moderation_notification_target_path(notification) if notification.classroom_moderation?
    return moderation_notification_target_path(notification) if notification.moderation?
    return group_lifecycle_notification_target_path(notification) if notification.group_lifecycle?
    return group_admin_transfer_notification_target_path(notification) if notification.group_admin_transfer_workflow?
    return classroom_lifecycle_notification_target_path(notification) if notification.classroom_lifecycle?
    return group_membership_notification_target_path(notification) if notification.group_membership_workflow?

    case notification.action
    when "announcement_published"
      readable_announcement_notification?(notification) ? announcement_path(notification.notifiable) : announcements_path
    when "book_friendship_requested"
      return root_path unless current_user && notification_policy_allows?(current_user, :manage_relationships?)

      account_relationships_path(tab: "received_book_friend_requests", anchor: "received-book-friend-requests")
    when "book_friendship_accepted"
      actor = notification.actor
      actor && notification_policy_allows?(actor, :show?) ? user_path(actor) : root_path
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

  private

  def readable_classroom_notification_post(notification)
    jjaek = if notification.classroom_private_comment_created?
      notification.notifiable&.classroom_jjaek
    else
      notification.notifiable unless notification.notifiable&.deleted?
    end
    jjaek if jjaek&.private_post? && notification_policy_allows?(jjaek, :show?)
  end

  def readable_classroom_lifecycle_event(notification)
    event = notification.notifiable
    return unless event&.classroom && current_user

    event if event.teacher_id == current_user.id || notification_policy_allows?(event.classroom, :admin_show?)
  end

  def classroom_lifecycle_notification_target_path(notification)
    return classroom_transfer_notification_target_path(notification) if notification.classroom_transfer_workflow?

    classroom = notification.notifiable&.classroom
    if classroom
      return admin_classroom_path(classroom) if notification_policy_allows?(classroom, :admin_show?)
      return classroom_path(classroom) if notification_policy_allows?(classroom, :show?)
    end

    policy(Classroom).index? ? classrooms_path : root_path
  end

  def classroom_transfer_notification_event(notification)
    return unless current_user && notification.recipient_id == current_user.id

    event = notification.notifiable
    event if event.is_a?(ClassroomLifecycleEvent)
  end

  def classroom_transfer_role_revoked?(notification, event)
    notification.classroom_transfer_completed? && event.transfer_request&.authority_platform? &&
      event.previous_teacher_id == notification.recipient_id
  end

  def classroom_transfer_notification_target_path(notification)
    event = classroom_transfer_notification_event(notification)
    classroom = event&.classroom
    return notifications_path unless classroom

    request = event.transfer_request
    if request&.target_teacher_id != current_user.id && !classroom_transfer_role_revoked?(notification, event)
      if notification.classroom_operation_restoration_requested? || request&.authority_platform?
        return admin_classroom_path(classroom) if notification_policy_allows?(classroom, :admin_show?)
      elsif notification_policy_allows?(classroom, :edit?)
        return edit_classroom_path(classroom)
      end
    end

    policy(Classroom).index? ? classrooms_path : notifications_path
  end

  def notification_policy_allows?(record, query, &check)
    check ||= -> { policy(record).public_send(query) }
    return check.call unless @notification_policy_results

    key = [ record.class.name, record.id, query ]
    @notification_policy_results.fetch(key) do
      @notification_policy_results[key] = check.call
    end
  end

  def group_admin_transfer_notification_event(notification)
    return unless current_user && notification.recipient_id == current_user.id

    event = notification.notifiable
    event if event.is_a?(GroupAdminTransferEvent)
  end

  def group_admin_transfer_notification_target_path(notification)
    request = group_admin_transfer_notification_event(notification)&.admin_transfer_request
    group = request&.group
    return groups_path unless group

    if notification.group_admin_transfer_requested? && notification_policy_allows?(request, :accept?) &&
        notification_policy_allows?(group, :show?)
      return groups_path(anchor: "received-group-admin-transfers")
    end
    if current_user.id == request.requester_id &&
        (notification.group_admin_transfer_rejected? || notification.group_admin_transfer_auto_cancelled?) &&
        notification_policy_allows?(group, :edit?)
      return edit_group_path(group, anchor: "group_operation_history")
    end
    return readable_group_path_or_fallback(group) if notification.group_admin_transfer_completed?

    groups_path
  end

  def readable_announcement_notification?(notification)
    announcement = notification.notifiable
    announcement && notification_policy_allows?(announcement, :show?)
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

  def classroom_moderation_notification_content(notification)
    action = notification.notifiable
    return unless action.is_a?(ModerationAction)

    case target = action.target
    when ClassroomJjaek then [ target, target ]
    when ClassroomComment then [ target, target.classroom_jjaek ]
    end
  end

  def readable_classroom_moderation_notification_content?(target, post)
    return false unless post&.classroom && !post.private_post? && !post.deleted?

    notification_policy_allows?(target, :view_original_content?) do
      classroom_content_moderation_policy(target).view_original_content?
    end
  end

  def classroom_moderation_notification_target_path(notification)
    target, post = classroom_moderation_notification_content(notification)
    if readable_classroom_moderation_notification_content?(target, post)
      if target.is_a?(ClassroomComment)
        return classroom_jjaek_path(post.classroom_id, post, comments: "1", anchor: dom_id(target))
      end

      return classroom_jjaek_path(post.classroom_id, post)
    end

    return notifications_path unless post&.classroom && !post.private_post?

    classroom = post.classroom
    readable_classroom = notification_policy_allows?(classroom, :read?) do
      ClassroomFeedPolicy.new(current_student || current_user, classroom).read?
    end
    readable_classroom ? classroom_path(classroom) : notifications_path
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
