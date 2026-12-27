class ClassroomTeacherProfilePolicy < ClassroomFeedPolicy
  def create_private_jjaek?
    user.is_a?(Student) && create? && record.teacher.eligible_teacher?
  end
end
