module OperationHistoryHelper
  GROUP_LIFECYCLE_DETAILS = {
    "opening_requested" => "application_purpose",
    "opening_rejected" => "rejection_reason",
    "reactivation_rejected" => "rejection_reason",
    "operations_closed" => "closure_reason",
    "operations_closed_by_admin" => "closure_reason",
    "reactivation_requested" => "reactivation_reason"
  }.freeze

  GROUP_TRANSFER_PUBLIC_REASONS = {
    "target_membership_left" => "membership",
    "target_membership_removed" => "membership",
    "target_membership_banned" => "membership",
    "target_activity_suspended" => "membership",
    "target_account_suspended" => "account",
    "target_account_withdrawn" => "account",
    "requester_account_suspended" => "account",
    "requester_account_withdrawn" => "account",
    "admin_changed" => "admin",
    "group_operation_suspended" => "operation",
    "group_operations_closed" => "operation"
  }.freeze

  CLASSROOM_TRANSFER_CANCELLATION_REASON_VISIBILITY = {
    "classroom_closed" => :teacher,
    "classroom_suspended" => :teacher,
    "classroom_restored" => :teacher,
    "target_qualification_revoked" => :admin,
    "requester_qualification_revoked" => :admin,
    "target_account_suspended" => :admin,
    "target_account_withdrawn" => :admin,
    "requester_admin_role_revoked" => :admin
  }.freeze

  def group_operation_history_entries(lifecycle_events:, operation_actions:, show_internal_notes:, admin_transfer_events: [])
    records = lifecycle_events.to_a + admin_transfer_events.to_a + operation_actions.to_a
    ordered = records.sort_by do |record|
      kind_order = case record
      when ModerationAction then 2
      when GroupAdminTransferEvent then 1
      else 0
      end
      [ record.created_at, kind_order, record.id ]
    end
    ordered.reverse.map do |record|
      case record
      when ModerationAction
        group_platform_history_entry(record, show_internal_notes:)
      when GroupAdminTransferEvent
        group_admin_transfer_history_entry(record)
      else
        group_lifecycle_history_entry(record)
      end
    end
  end

  def group_platform_history_entry(record, show_internal_notes:)
    details = []
    if record.public_reason.present?
      reason = record.action_type == "suspend_group_operation" ? Group.suspension_reason_label(record.public_reason) : record.public_reason
      details << { key: "reason", label: t("groups.lifecycle_history.platform.reason"), text: reason }
    end
    if show_internal_notes && record.internal_note.present?
      details << { key: "memo", label: t("groups.lifecycle_history.platform.memo"), text: record.internal_note }
    end

    {
      title: t("groups.lifecycle_history.platform.events.#{record.action_type}"),
      actor: record.actor&.name || t("groups.lifecycle_history.actor.unknown"),
      actor_role: (:global_admin if record.actor && record.action_type.in?(%w[suspend_group_operation restore_group_operation])),
      highlighted: true,
      time: operation_history_time(record.created_at),
      data: { history_kind: "platform", history_entry: record.action_type },
      details:
    }
  end

  def classroom_operation_history_entries(classroom, admin_view:, show_application_description:)
    classroom.lifecycle_events.includes(:actor, :teacher, :previous_teacher, transfer_request: [ :requester, :target_teacher ])
      .order(created_at: :desc, id: :desc).map do |event|
      classroom_operation_history_entry(event, admin_view:, show_application_description:)
    end
  end

  def classroom_operation_history_entry(event, admin_view:, show_application_description: false)
    details = classroom_transfer_details(event, admin_view:)
    detail = event.detail_label unless event.teacher_transfer_auto_cancelled?
    if detail.present? && (!event.opening_requested? || show_application_description)
      label = if event.opening_requested?
        t("classrooms.fields.description")
      elsif event.cause.present?
        t("classrooms.history.cause")
      else
        t("classrooms.history.reason")
      end
      details << { label:, text: detail }
    end

    {
      title: t("classrooms.events.#{event.event_type}"),
      actor: classroom_history_actor(event, admin_view:),
      actor_role: classroom_history_actor_role(event),
      highlighted: event.operation_suspended? || event.operation_restored? || event.teacher_transferred?,
      time: operation_history_time(event.created_at),
      data: { classroom_event: event.event_type },
      details:
    }
  end

  def account_operation_history_entry(event_type:, occurred_at:, action:)
    entry = {
      title: t("admin.users.account_history.events.#{event_type}.title"),
      time: operation_history_time(occurred_at),
      data: {},
      details: []
    }
    return entry unless action

    reason = action.action_type_suspend? ? User.suspension_reason_label(action.public_reason) : action.public_reason
    details = [ { key: "reason", label: t("admin.users.account_history.reason"), text: reason } ]
    if action.internal_note.present?
      details << { key: "memo", label: t("admin.users.account_history.memo"), text: action.internal_note }
    end

    entry.merge(
      actor: action.actor.name,
      actor_role: :global_admin,
      action_badge: true,
      highlighted: true,
      data: { account_moderation_action: action.action_type },
      details:
    )
  end

  def content_operation_history_entry(action)
    actor_role = { "platform" => :global_admin, "group" => :group_admin, "classroom" => :lead_teacher }[action.moderation_authority]
    details = [ {
      key: "reason", label: t("admin.jjaeks.moderation.reason"), text: moderation_action_reason_label(action),
      data: { moderation_detail: "reason" }
    } ]
    if action.internal_note.present?
      details << {
        key: "memo", label: t("admin.jjaeks.moderation.memo"), text: action.internal_note,
        data: { role: "internal-note", moderation_detail: "memo" }
      }
    end

    {
      title: t("admin.jjaeks.moderation.actions.#{action.action_type}"),
      actor: action.actor.name,
      actor_role:,
      action_badge: true,
      highlighted: true,
      time: operation_history_time(action.created_at),
      data: { moderation_history_entry: action.id },
      details:
    }
  end

  def operation_history_action_badge(label)
    tag.span(label, class: "inline-flex rounded-full bg-amber-100 px-2 py-0.5 text-xs text-amber-900",
             data: { history_action: true })
  end

  private

  def operation_history_time(created_at)
    tag.time(l(created_at, format: :short), datetime: created_at.iso8601)
  end

  def group_lifecycle_history_entry(event)
    details = []
    detail_key = GROUP_LIFECYCLE_DETAILS[event.event_type]
    if detail_key && event.detail.present?
      details << { key: detail_key, label: t("groups.lifecycle_history.details.#{detail_key}"), text: event.detail }
    end

    {
      title: t("groups.lifecycle_history.events.#{event.event_type}"),
      actor: event.actor&.name || t("groups.lifecycle_history.actor.unknown"),
      actor_role: group_history_actor_role(event),
      time: operation_history_time(event.created_at),
      data: { history_kind: "lifecycle", history_entry: event.event_type },
      details:
    }
  end

  def group_history_actor_role(event)
    return unless event.actor

    case event.event_type
    when "opening_approved", "opening_rejected", "reactivation_approved", "reactivation_rejected",
         "operations_reactivated", "operations_closed_by_admin"
      :global_admin
    when "opening_requested", "opening_cancelled", "operations_closed", "reactivation_requested", "reactivation_withdrawn"
      :group_admin
    end
  end

  def group_admin_transfer_history_entry(event)
    request = event.admin_transfer_request
    requester_key, target_key = event.accepted? ? %w[previous_admin new_admin] : %w[requester target]
    details = [
      { key: requester_key, label: t("groups.lifecycle_history.admin_transfer.#{requester_key}"), text: request.requester.name },
      { key: target_key, label: t("groups.lifecycle_history.admin_transfer.#{target_key}"), text: request.target.name }
    ]
    if event.automatically_cancelled? && (reason = GROUP_TRANSFER_PUBLIC_REASONS[request.cancellation_reason])
      details << { key: "reason", label: t("groups.lifecycle_history.admin_transfer.reason"),
                   text: t("groups.lifecycle_history.admin_transfer.public_reasons.#{reason}") }
    end

    actor = event.actor
    actor_name = actor.name
    if actor.active_account? && policy(actor).show?
      actor_name = link_to actor_name, user_path(actor), class: "hover:underline"
    end
    actor_role = { "group_admin" => :group_admin, "member" => :regular, "platform" => :global_admin }.fetch(event.authority)

    {
      title: t("groups.lifecycle_history.admin_transfer.events.#{event.event_type}"),
      actor: actor_name,
      actor_role:,
      actor_role_label: (t("groups.members.roles.member") if actor_role == :regular),
      highlighted: event.accepted?,
      time: operation_history_time(event.created_at),
      data: { history_kind: "admin_transfer", history_entry: event.event_type, admin_transfer_request_id: request.id },
      details:
    }
  end

  def classroom_history_actor(event, admin_view:)
    return t("classrooms.history.system") if event.teacher_transfer_auto_cancelled?

    actor = event.actor
    return t("classrooms.history.system") unless actor
    return link_to actor.name, admin_user_path(actor), class: "hover:underline" if admin_view

    if event.teacher_transfer_cancelled? && event.transfer_request.authority_platform?
      return t("notifications.authorities.platform")
    end
    return actor.name unless actor.active_account? && policy(actor).show?

    link_to actor.name, user_path(actor), class: "hover:underline"
  end

  def classroom_history_actor_role(event)
    return unless event.actor && (event.cause.nil? || event.operation_restored?)

    case event.event_type
    when "opening_requested", "opening_cancelled", "operations_closed", "operation_restoration_requested"
      :lead_teacher
    when "opening_approved", "opening_rejected", "operation_suspended", "operation_restored"
      :global_admin
    when "teacher_transferred"
      event.transfer_authority == "platform" ? :global_admin : :lead_teacher
    when "teacher_transfer_requested", "teacher_transfer_cancelled"
      event.transfer_request.authority_platform? ? :global_admin : :lead_teacher
    when "teacher_transfer_rejected"
      :teacher
    end
  end

  def classroom_transfer_details(event, admin_view:)
    case event.event_type
    when "teacher_transfer_requested", "teacher_transfer_cancelled"
      [ classroom_history_transfer_target(event.transfer_request) ]
    when "teacher_transferred"
      [
        { key: "previous_teacher", label: t("classrooms.history.previous_teacher"), text: event.previous_teacher.name },
        { key: "new_teacher", label: t("classrooms.history.new_teacher"), text: event.teacher.name }
      ]
    when "teacher_transfer_rejected"
      [ classroom_history_transfer_requester(event.transfer_request, admin_view:) ]
    when "teacher_transfer_auto_cancelled"
      request = event.transfer_request
      details = [ classroom_history_transfer_requester(request, admin_view:), classroom_history_transfer_target(request) ]
      reason = request.cancellation_reason
      visibility = CLASSROOM_TRANSFER_CANCELLATION_REASON_VISIBILITY[reason]
      if visibility == :teacher || (visibility == :admin && admin_view)
        details << { key: "cause", label: t("classrooms.history.cause"), text: t("classrooms.history.transfer_cancellation_causes.#{reason}") }
      end
      details
    else
      []
    end
  end

  def classroom_history_transfer_requester(request, admin_view:)
    name = if request.authority_platform? && !admin_view
      t("notifications.authorities.platform")
    else
      request.requester.name
    end
    { key: "requester", label: t("classrooms.history.requester"), text: name }
  end

  def classroom_history_transfer_target(request)
    { key: "target_teacher", label: t("classrooms.transfer.target"), text: request.target_teacher.name }
  end
end
