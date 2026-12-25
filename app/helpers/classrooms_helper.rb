module ClassroomsHelper
  def classroom_management_settings_path(classroom)
    access = policy(classroom)
    return manage_classroom_path(classroom) if access.manage?

    settings_classroom_path(classroom) if access.view_closed_settings?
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

  def classroom_status_badge(classroom)
    classes = case classroom.current_status
    when :active then "bg-emerald-100 text-emerald-800"
    when :pending_approval then "bg-amber-100 text-amber-900"
    when :suspended, :rejected then "bg-red-100 text-red-800"
    else "bg-stone-100 text-stone-700"
    end

    tag.span(t("classrooms.statuses.#{classroom.current_status}"), class: "inline-flex rounded-full px-2 py-1 text-xs #{classes}")
  end
end
