module NotificationPresentationHelper
  def notification_message(notification)
    if notification.classroom_private_content?
      post = readable_classroom_notification_post(notification)
      return t("notifications.messages.classroom_private_content_unavailable") unless post

      return t("notifications.messages.#{notification.action}_html",
               classroom_name: notification_classroom_identity(post.classroom), actor_name: notification_actor_identity(notification))
    end

    return announcement_notification_message(notification) if notification.announcement_published?
    return classroom_moderation_notification_message(notification) if notification.classroom_moderation?
    return moderation_notification_message(notification) if notification.moderation?
    return group_lifecycle_notification_message(notification) if notification.group_lifecycle?
    return group_admin_transfer_notification_message(notification) if notification.group_admin_transfer_workflow?
    return classroom_lifecycle_notification_message(notification) if notification.classroom_lifecycle?
    return group_membership_notification_message(notification) if notification.group_membership_workflow?
    return comment_notification_message(notification) if notification.comment_created?
    return requote_notification_message(notification) if notification.requote_created?

    if notification.profile_jjaek_created? &&
        (!readable_profile_jjaek_notification?(notification) || !notification_policy_allows?(notification.notifiable, :view_original_content?))
      return t("notifications.messages.profile_jjaek_unavailable")
    end

    t("notifications.messages.#{notification.action}_html", actor_name: notification_actor_identity(notification))
  end

  def notification_public_reason(notification)
    return classroom_lifecycle_notification_public_reason(notification) if notification.classroom_lifecycle?

    if notification.group_admin_transfer_workflow?
      return unless notification.group_admin_transfer_auto_cancelled?

      event = group_admin_transfer_notification_event(notification)
      category = event&.admin_transfer_request&.public_cancellation_reason_category if event&.automatically_cancelled?
      return t("groups.lifecycle_history.admin_transfer.public_reasons.#{category}") if category

      return
    end

    if notification.group_opening_rejected? || notification.group_reactivation_rejected?
      event = notification.notifiable
      return event.detail if event.is_a?(GroupLifecycleEvent) && notification.action == "group_#{event.event_type}"

      return
    end

    return unless notification.moderation?

    action = notification.notifiable
    return unless action&.public_reason.present?

    case action.target_type
    when "User"
      User.suspension_reason_label(action.public_reason)
    when "Group"
      Group.suspension_reason_label(action.public_reason)
    when "GroupMembership", "GroupMemberBan"
      action.public_reason
    when "Jjaek", "Comment"
      action.action_type_hide? ? jjaek_hide_reason_label(action.public_reason) : action.public_reason
    when "ClassroomJjaek", "ClassroomComment"
      moderation_action_reason_label(action)
    end
  end

  def notification_official_image(notification)
    if notification.group_admin_transfer_workflow?
      if notification.group_admin_transfer_auto_cancelled?
        return render "announcements/system_logo", image_class: "size-6 shrink-0 rounded-md object-contain"
      end

      group = group_admin_transfer_notification_event(notification)&.admin_transfer_request&.group
      # The body already shows the official club thumbnail when access permits it.
      return if group && notification_policy_allows?(group, :show?)

      return notification_group_thumbnail(nil)
    end

    classroom_transfer_notification_image(notification)
  end

  private

  def classroom_transfer_notification_image(notification)
    return unless notification.classroom_transfer_workflow?

    event = classroom_transfer_notification_event(notification)
    return unless event&.classroom_name.present?

    return unless notification.classroom_transfer_auto_cancelled? || event.transfer_request&.authority_platform?

    render "announcements/system_logo", image_class: "size-6 shrink-0 rounded-md object-contain"
  end

  def comment_notification_message(notification)
    return t("notifications.messages.comment_unavailable") unless readable_comment_notification?(notification)

    comment = notification.notifiable
    if comment.hidden? && !notification_policy_allows?(comment, :view_original_content?)
      return t("notifications.messages.comment_unavailable")
    end

    actor_name = notification_actor_identity(notification)
    jjaek = comment.jjaek
    if jjaek.profile_conversation?
      t("notifications.messages.profile_comment_created_html", actor_name:)
    elsif jjaek.group.present?
      t("notifications.messages.group_comment_created_html", group_name: notification_group_identity(jjaek.group), actor_name:)
    else
      t("notifications.messages.comment_created_html", actor_name:)
    end
  end

  def requote_notification_message(notification)
    return t("notifications.messages.requote_unavailable") unless readable_requote_notification?(notification)

    requote = notification.notifiable
    actor_name = notification_actor_identity(notification)
    return t("notifications.messages.requote_created_html", actor_name:) unless requote.group

    key = requote.quoted_jjaek&.group_id == requote.group_id ? :group_inner_requote_created_html : :group_requote_created_html
    t("notifications.messages.#{key}", actor_name:, group_name: notification_group_identity(requote.group))
  end

  def announcement_notification_message(notification)
    return t("announcements.notification.unavailable") unless readable_announcement_notification?(notification)

    announcement = notification.notifiable
    sender = if announcement.group
      notification_group_identity(announcement.group)
    else
      notification_system_identity(t("users.platform_operator_name"))
    end
    t("announcements.notification.published_html", sender:, title: announcement.title)
  end

  def group_membership_notification_message(notification)
    event = notification.notifiable
    return t("notifications.membership.unavailable") unless event

    fallback = t("notifications.membership.group_fallback")
    options = if notification.show_actor_avatar?
      { group_name: notification_group_label(event.group, fallback:), actor_name: notification_actor_identity(notification) }
    else
      { group_name: notification_group_label(event.group, fallback:) }
    end
    t("notifications.messages.#{notification.action}_html", **options)
  end

  def group_lifecycle_notification_message(notification)
    event = notification.notifiable
    return t("notifications.lifecycle.unavailable") unless event

    group = event.group
    group_name = notification_group_label(group, fallback: t("notifications.lifecycle.group_fallback"))
    if notification.show_actor_avatar? && group && notification_policy_allows?(group, :view_admin_details?) &&
        notification.actor&.active_account? && notification.actor_id == event.actor_id
      return t("notifications.messages.#{notification.action}_with_applicant_html",
               group_name:, actor_name: notification_actor_identity(notification))
    end

    options = { group_name: }
    if notification.action.in?(%w[group_opening_approved group_opening_rejected group_reactivation_approved group_reactivation_rejected])
      options[:authority] = notification_platform_subject
    end
    t("notifications.messages.#{notification.action}_html", **options)
  end

  def group_admin_transfer_notification_message(notification)
    event = group_admin_transfer_notification_event(notification)
    group = event&.admin_transfer_request&.group
    return t("notifications.group_admin_transfer.unavailable") unless group

    group_name = notification_group_label(group, fallback: t("notifications.lifecycle.group_fallback"))
    key = notification.action
    if notification.group_admin_transfer_auto_cancelled?
      t("notifications.messages.#{key}_html", group_name:)
    elsif notification.actor_id == event.actor_id && notification.actor&.active_account? &&
        notification_policy_allows?(group, :show?)
      t("notifications.messages.#{key}_html", group_name:, actor_name: notification_actor_identity(notification))
    else
      t("notifications.messages.#{key}_without_actor_html", group_name:)
    end
  end

  def classroom_lifecycle_notification_message(notification)
    return classroom_transfer_notification_message(notification) if notification.classroom_transfer_workflow?

    event = readable_classroom_lifecycle_event(notification)
    return t("classrooms.notifications.unavailable") unless event

    key = "classrooms.notifications.#{event.event_type}"
    options = { name: notification_classroom_identity(event.classroom) }
    case event.event_type
    when "opening_requested", "opening_cancelled", "operations_closed"
      actor = notification.actor if event.cause.blank? && notification.actor_id == event.actor_id
      if actor&.active_account?
        key += "_by_teacher"
        avatar = user_avatar_image(actor, size: 128, alt: "", class: "size-6 shrink-0 rounded-full object-cover")
        options[:actor_name] = notification_identity(actor.name, avatar)
      end
    when "opening_approved", "opening_rejected", "operation_restored"
      options[:authority] = notification_platform_subject
    when "operation_suspended"
      if event.cause.blank?
        key += "_by_admin"
        options[:authority] = notification_platform_subject
      end
    end
    t("#{key}_html", **options)
  end

  def classroom_transfer_notification_message(notification)
    event = classroom_transfer_notification_event(notification)
    return t("classrooms.notifications.unavailable") unless event&.classroom_name.present?

    request = event.transfer_request
    platform = request&.authority_platform?
    key = if classroom_transfer_role_revoked?(notification, event)
      "transfer_role_revoked"
    else
      notification.action.delete_prefix("classroom_")
    end
    options = { name: notification_classroom_identity(event.classroom, name: event.classroom_name) }

    if platform && (notification.classroom_transfer_requested? || notification.classroom_transfer_cancelled?)
      key += "_by_admin"
      options[:authority] = t("classrooms.notifications.transfer_platform_name")
    end

    unless notification.classroom_transfer_auto_cancelled? || (platform && notification.classroom_transfer_cancelled?)
      teacher = platform && notification.classroom_transfer_requested? ? request.previous_teacher : notification.actor
      if teacher&.active_account?
        options[:teacher] = notification_person_identity(teacher)
      else
        key += "_without_teacher"
      end
    end

    t("classrooms.notifications.#{key}_html", **options)
  end

  def classroom_lifecycle_notification_public_reason(notification)
    return if notification.classroom_transfer_workflow?

    event = readable_classroom_lifecycle_event(notification)
    return unless event

    case event.event_type
    when "opening_rejected", "operation_suspended", "operation_restored", "operations_closed", "automatically_closed"
      event.detail_label
    when "opening_cancelled"
      event.detail_label if event.cause.present?
    end
  end

  def classroom_moderation_notification_message(notification)
    action = notification.notifiable
    return t("notifications.moderation.unavailable") unless action.is_a?(ModerationAction)

    target, post = classroom_moderation_notification_content(notification)
    if readable_classroom_moderation_notification_content?(target, post)
      classroom_name = notification_classroom_identity(post.classroom)
    end

    key = "notifications.messages.#{notification.action}"
    if action.classroom_authority?
      classroom_name ||= t("notifications.moderation.classroom_fallback")
      return t("#{key}_html", classroom_name:)
    end
    return t("notifications.moderation.unavailable") unless action.platform_authority?

    message = t("#{key}_by_platform_html", authority: notification_platform_subject)
    return message unless classroom_name

    t("notifications.moderation.classroom_context_html", classroom_name:, message:)
  end

  def moderation_notification_message(notification)
    action = notification.notifiable
    return t("notifications.moderation.unavailable") unless action

    options = case action.target_type
    when "Group"
      { authority: notification_platform_subject,
        group_name: notification_group_label(action.target, fallback: t("notifications.moderation.group_fallback")) }
    when "GroupMembership", "GroupMemberBan"
      group_name = notification_group_label(notification_membership_group(action), fallback: t("notifications.authorities.group"))
      { authority: t("notifications.authorities.group_subject_html", name: group_name) }
    when "Jjaek", "Comment"
      return content_moderation_notification_message(notification, action)
    else
      { authority: notification_platform_subject }
    end
    t("notifications.messages.#{notification.action}_html", **options)
  end

  def content_moderation_notification_message(notification, action)
    target = action.target
    jjaek = target.is_a?(Comment) ? target.jjaek : target
    group = jjaek.group if jjaek&.group && notification_policy_allows?(jjaek, :show?)
    key = "notifications.messages.#{notification.action}_html"

    if action.group_authority?
      name = group ? notification_group_identity(group) : t("notifications.authorities.group")
      return t(key, authority: t("notifications.authorities.group_subject_html", name:))
    end

    message = t(key, authority: notification_platform_subject)
    return message unless action.platform_authority? && group && !jjaek.deleted?

    t("notifications.moderation.group_context_html", group_name: notification_group_identity(group), message:)
  end

  def notification_actor_identity(notification)
    notification_person_identity(notification.sender)
  end

  def notification_person_identity(sender)
    image_class = "size-6 shrink-0 rounded-full object-cover"
    if sender.is_a?(Student)
      name = sender.name
      avatar = student_avatar_image(sender, alt: "", class: image_class)
    else
      name = user_display_name(sender)
      avatar = if current_student
        image_tag user_avatar_path(sender, size: 128), alt: "", class: image_class
      else
        user_avatar_image(sender, size: 128, alt: name, class: image_class, aria: { hidden: true })
      end
    end
    notification_identity(name, avatar)
  end

  def notification_group_label(group, fallback:)
    return fallback unless group
    return group.name unless notification_policy_allows?(group, :show?)

    notification_group_identity(group)
  end

  def notification_group_identity(group)
    notification_identity(group.name, notification_group_thumbnail(group))
  end

  def notification_group_thumbnail(group)
    if group&.profile_image&.attached?
      image_tag group_profile_image_path(group), alt: "", loading: "lazy", class: "size-6 shrink-0 rounded-md object-cover"
    else
      render "shared/profile_image_placeholder", image_class: "size-6", element: :span
    end
  end

  def notification_classroom_identity(classroom, name: classroom.name)
    notification_identity(name, notification_classroom_thumbnail)
  end

  def notification_classroom_thumbnail
    render "shared/profile_image_placeholder", image_class: "size-6", element: :span
  end

  def notification_system_identity(name)
    avatar = render "announcements/system_logo", image_class: "size-6 shrink-0 rounded-md object-contain"
    notification_identity(name, avatar)
  end

  def notification_platform_subject
    name = notification_system_identity(t("notifications.authorities.platform"))
    t("notifications.authorities.platform_subject_html", name:)
  end

  def notification_identity(name, avatar)
    thumbnail = tag.span(avatar, class: "me-1 inline-block align-middle")
    tag.span(safe_join([ thumbnail, name ]), data: { notification_identity: true })
  end
end
