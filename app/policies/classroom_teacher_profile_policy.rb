class ClassroomTeacherProfilePolicy < ClassroomFeedPolicy
  def create_private_jjaek?
    user.is_a?(Student) && create? && record.teacher.teacher? && record.teacher.moderation_status == :active
  end
end
