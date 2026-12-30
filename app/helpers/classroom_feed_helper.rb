module ClassroomFeedHelper
  def classroom_actor_profile_link(actor, classroom, **options, &block)
    path = classroom_actor_profile_path(actor, classroom)
    path ? link_to(path, data: { turbo_frame: "_top" }, **options, &block) : capture(&block)
  end

  def classroom_actor_avatar(actor, size: 128, **options)
    if actor.is_a?(Student)
      student_avatar_image(actor, **options)
    elsif student_portal_student
      image_tag user_avatar_path(actor, size:), **options
    else
      user_avatar_image(actor, size:, **options)
    end
  end

  def classroom_content_with_hashtags(jjaek)
    source = jjaek.content
    parts = []
    offset = 0
    source.scan(Tag::HASHTAG_PATTERN) do
      match = Regexp.last_match
      parts << source[offset...match.begin(0)]
      name = Tag.canonical_name(match[1])
      parts << if name
        link_to(match[0], classroom_path(jjaek.classroom, tag: name),
                class: "font-semibold text-amber-700 hover:text-amber-800 underline underline-offset-2")
      else
        match[0]
      end
      offset = match.end(0)
    end
    parts << source[offset..]
    safe_join(parts)
  end

  def classroom_content_moderation_policy(record)
    ClassroomContentModerationPolicy.new(student_portal_student || current_user, record)
  end

  def classroom_content_hide(record)
    @classroom_hides.to_h.fetch(record.class.name, {})[record.id]
  end

  def classroom_content_history(record)
    @classroom_moderation_history.to_h.fetch(record.class.name, {}).fetch(record.id, [])
  end

  def classroom_moderation_operation(record)
    moderation = classroom_content_moderation_policy(record)
    return "hide" if moderation.hide?
    "restore" if moderation.restore? { classroom_content_hide(record) }
  end

  def classroom_moderation_form_path(record, operation:, submit: false, **return_params)
    options = return_params.merge(operation:)
    if record.is_a?(ClassroomComment)
      post = record.classroom_jjaek
      if submit
        classroom_jjaek_comment_moderation_path(post.classroom, post, record, options)
      else
        new_classroom_jjaek_comment_moderation_path(post.classroom, post, record, options)
      end
    elsif submit
      classroom_jjaek_moderation_path(record.classroom, record, options)
    else
      new_classroom_jjaek_moderation_path(record.classroom, record, options)
    end
  end

  def classroom_hidden_title(record, hide)
    return t("classroom_feed.moderation.hidden") unless hide

    type = record.is_a?(ClassroomComment) ? "comment" : "jjaek"
    source = hide.classroom_authority? ? "teacher" : "platform"
    t("classroom_feed.moderation.hidden_#{type}_by_#{source}")
  end

  private

  def classroom_actor_profile_path(actor, classroom)
    viewer = student_portal_student || current_user
    if actor.is_a?(Student)
      classroom_student_profile_path(classroom, actor) if ClassroomStudentProfilePolicy.new(viewer, actor).show?
    elsif actor.id == classroom.teacher_id && ClassroomTeacherProfilePolicy.new(viewer, classroom).read?
      classroom_teacher_profile_path(classroom)
    end
  end
end
