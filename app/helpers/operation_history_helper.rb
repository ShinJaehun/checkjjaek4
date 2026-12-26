module OperationHistoryHelper
  GROUP_LIFECYCLE_DETAILS = {
    "opening_requested" => "application_purpose",
    "opening_rejected" => "rejection_reason",
    "reactivation_rejected" => "rejection_reason",
    "operations_closed" => "closure_reason",
    "reactivation_requested" => "reactivation_reason"
  }.freeze

  def group_operation_history_entries(lifecycle_events:, operation_actions:, show_internal_notes:, chronological:)
    records = lifecycle_events.to_a + operation_actions.to_a
    ordered = records.sort_by do |record|
      kind_order = record.is_a?(ModerationAction) ? 1 : 0
      chronological ? [ record.created_at, record.id, kind_order ] : [ record.created_at, kind_order, record.id ]
    end
    ordered.reverse! unless chronological

    ordered.map do |record|
      if record.is_a?(ModerationAction)
        group_platform_history_entry(record, show_internal_notes:)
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
      badge: t("groups.lifecycle_history.platform.badge"),
      actor: group_history_actor_label(record),
      time: operation_history_time(record.created_at),
      data: { history_kind: "platform", history_entry: record.action_type },
      details:
    }
  end

  def classroom_operation_history_entries(classroom, admin_view:, show_application_description:, chronological:)
    direction = chronological ? :asc : :desc
    classroom.lifecycle_events.includes(:actor).order(created_at: direction, id: direction).map do |event|
      details = []
      detail = event.detail_label
      if detail.present? && (!event.opening_requested? || show_application_description)
        label = t(event.opening_requested? ? "classrooms.fields.description" : "classrooms.history.reason")
        details << { label:, text: detail }
      end

      {
        title: t("classrooms.events.#{event.event_type}"),
        actor: classroom_history_actor(event, admin_view:),
        time: operation_history_time(event.created_at),
        data: { classroom_event: event.event_type },
        details:
      }
    end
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
      actor: group_history_actor_label(event),
      time: operation_history_time(event.created_at),
      data: { history_kind: "lifecycle", history_entry: event.event_type },
      details:
    }
  end

  def group_history_actor_label(record)
    return t("groups.lifecycle_history.actor.unknown") unless record.actor

    role = case record
    when GroupLifecycleEvent
      case record.event_type
      when "opening_approved", "opening_rejected", "reactivation_approved", "reactivation_rejected"
        :system_admin
      when "opening_requested", "opening_cancelled", "operations_closed", "reactivation_requested", "reactivation_withdrawn"
        :group_admin
      end
    when ModerationAction
      :system_admin if record.action_type.in?(%w[suspend_group_operation restore_group_operation])
    end
    return record.actor.name unless role

    t("groups.lifecycle_history.actor.label", role: t("groups.lifecycle_history.actor.roles.#{role}"), name: record.actor.name)
  end

  def classroom_history_actor(event, admin_view:)
    actor = event.actor
    return t("classrooms.history.system") unless actor

    label = case event.event_type
    when "opening_requested" then t("classrooms.teacher_name", name: actor.name)
    when "opening_approved" then t("classrooms.history.approver", name: actor.name)
    else actor.name
    end

    link_to label, admin_view ? admin_user_path(actor) : user_path(actor), class: "hover:underline"
  end
end
