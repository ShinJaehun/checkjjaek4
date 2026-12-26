module ClassroomsHelper
  def classroom_management_settings_path(classroom)
    edit_classroom_path(classroom) if policy(classroom).edit?
  end

  def classroom_management_destinations(classroom)
    destinations = {}
    if policy(classroom).view_students?
      destinations[:students] = [ "classrooms.management.students", classroom_students_path(classroom) ]
    end
    if policy(classroom).manage_content?
      destinations[:content] = [ "classrooms.management.content", content_classroom_path(classroom) ]
    end
    if (path = classroom_management_settings_path(classroom))
      destinations[:settings] = [ "classrooms.management.settings", path ]
    end
    destinations
  end

  def classroom_status_badge(classroom, badge_class: "inline-flex rounded-full px-2 py-1 text-xs")
    classes = case classroom.current_status
    when :active then "bg-emerald-100 text-emerald-800"
    when :pending_approval then "bg-amber-100 text-amber-900"
    when :suspended, :rejected then "bg-red-50 text-red-700"
    else "bg-stone-200 text-stone-700"
    end

    tag.span(t("classrooms.statuses.#{classroom.current_status}"), class: "#{badge_class} #{classes}")
  end

  def classroom_history_actor(event, admin_view:)
    actor = event.actor
    return t("classrooms.history.system") unless actor

    label = case event.event_type
    when "opening_requested" then t("classrooms.teacher_name", name: actor.name)
    when "opening_approved"
      if admin_view
        t("classrooms.history.admin_approver", id: event.actor_id, name: actor.name)
      else
        t("classrooms.history.approver", name: actor.name)
      end
    else actor.name
    end

    link_to label, admin_view ? admin_user_path(actor) : user_path(actor), class: "hover:underline"
  end
end
