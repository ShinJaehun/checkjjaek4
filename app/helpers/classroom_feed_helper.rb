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

  private

  def classroom_actor_profile_path(actor, classroom)
    viewer = student_portal_student || current_user
    if actor.is_a?(Student)
      classroom_student_profile_path(classroom, actor) if ClassroomStudentProfilePolicy.new(viewer, actor).show?
    elsif actor.id == classroom.teacher_id && ClassroomTeacherProfilePolicy.new(viewer, classroom).show?
      classroom_teacher_profile_path(classroom)
    end
  end
end
