module ClassroomsHelper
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
