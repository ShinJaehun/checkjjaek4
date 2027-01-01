class ClassroomJjaekPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      classrooms = ClassroomFeedPolicy::ReadScope.new(user, Classroom.all).resolve
      posts = scope.where(classroom_id: classrooms.select(:id))
      case user
      when Student
        sent = posts.where(student_id: user.id).where.not(target_user_id: nil)
        own_conversations = sent.or(posts.where(target_student_id: user.id))
        teachers = User.active_accounts.where(teacher: true, global_admin: false, suspended_at: nil)
        current = matching_assignment(classrooms).where(teacher_id: teachers.select(:id))
          .where("classrooms.teacher_id = COALESCE(classroom_jjaeks.target_user_id, classroom_jjaeks.user_id)")
        past = classrooms.where("classroom_jjaeks.teacher_assignment_version < classrooms.teacher_assignment_version")
        posts.public_posts.or(own_conversations.where(classroom_id: current.or(past).select(:id)))
      when User
        return posts.public_posts if user.global_admin?

        current_posts = posts.where(classroom_id: matching_assignment(classrooms).select(:id))
        sent = current_posts.where(user_id: user.id).where.not(target_student_id: nil)
        posts.public_posts.or(sent).or(current_posts.where(target_user_id: user.id))
      else
        posts.none
      end
    end

    private

    def matching_assignment(classrooms)
      classrooms.where("classrooms.teacher_assignment_version = classroom_jjaeks.teacher_assignment_version")
    end
  end

  def show?
    return !record.private_post? if classroom_access.investigate?

    classroom_access.show? && (!record.private_post? || private_participant?)
  end

  def read_only_past_conversation?
    user.is_a?(Student) && record.private_post? && past_assignment? && show?
  end

  def create?
    classroom_access.create?
  end

  def update?
    interact? && record.authored_by?(user)
  end

  def destroy?
    manage_existing_interaction? && !record.deleted? && record.authored_by?(user)
  end

  def interact?
    manage_existing_interaction? && !record.deleted? && !record.hidden?
  end

  def manage_existing_interaction?
    return false unless create?
    return true unless record.private_post?

    current_assignment? && private_participant? && record.conversation_student.active?
  end

  private

  def private_participant?
    case user
    when User
      current_assignment? && user.id == record.conversation_teacher_id
    when Student
      return false unless user == record.conversation_student

      past_assignment? || (current_assignment? && record.classroom.teacher.eligible_teacher?)
    else false
    end
  end

  def current_assignment?
    record.teacher_assignment_version == record.classroom.teacher_assignment_version &&
      record.conversation_teacher_id == record.classroom.teacher_id
  end

  def past_assignment?
    record.teacher_assignment_version.present? && record.teacher_assignment_version < record.classroom.teacher_assignment_version
  end

  def classroom_access
    ClassroomFeedPolicy.new(user, record.classroom)
  end
end
