module ApplicationHelper
  def show_admin_navigation?
    admin_page = controller_path.start_with?("admin/")
    system_announcements = controller_path == "managed_announcements" && !request.path_parameters.key?(:group_id)
    (admin_page || system_announcements || @admin_navigation_path) && policy(User).view_admin_inventory?
  end

  def admin_navigation_path
    return @admin_navigation_path if @admin_navigation_path

    current_path = request.path.delete_suffix("/").delete_suffix(".#{request.path_parameters[:format]}")
    return admin_users_path if current_path == admin_root_path
    return current_path unless controller_path.start_with?("admin/jjaek_", "admin/comment_")

    return_path = @return_context_params[:return_to].to_s.split("?", 2).first
    return return_path if return_path&.start_with?("#{admin_users_path}/", "#{admin_groups_path}/")

    @jjaek.group_id ? admin_groups_path : admin_users_path
  end

  def user_validation_error_message(error)
    if I18n.locale == :ko && error.attribute == :handle && error.type == :taken
      error.message
    else
      error.full_message
    end
  end

  def validation_error_aria(form, attribute, describedby: [])
    error_ids = form.object.errors.where(attribute).each_index.map { |index| validation_error_id(form, attribute, index) }
    descriptions = [ *describedby, *error_ids ].compact

    { invalid: (true if error_ids.any?), describedby: (descriptions.join(" ") if descriptions.any?) }.compact
  end

  def validation_error_messages(form, attribute = nil)
    grouped_errors = form.object.errors.group_by_attribute
    grouped_errors = grouped_errors.slice(attribute) if attribute

    grouped_errors.flat_map do |field, errors|
      errors.map.with_index do |error, index|
        tag.span(yield(error), id: validation_error_id(form, field, index))
      end
    end
  end

  def validation_error_id(form, attribute, index)
    return form.field_id(attribute, :errors) if index.zero?

    form.field_id(attribute, :errors, index + 1)
  end

  def form_error_messages(messages, **attributes)
    return if messages.empty?
    return tag.p(messages.first, **attributes) if messages.one?

    attributes[:class] = class_names(attributes[:class], "list-disc pl-5")
    tag.ul(safe_join(messages.map { |message| tag.li(message) }), **attributes)
  end

  def unread_notifications_count
    actor = student_portal_student || current_user
    return 0 unless actor

    @unread_notifications_count ||= NotificationPolicy::Scope.new(actor, Notification.all).resolve.unread.count
  end

  def student_portal_student
    current_student if respond_to?(:current_student)
  end
end
