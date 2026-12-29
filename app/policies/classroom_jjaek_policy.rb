class ClassroomJjaekPolicy < ApplicationPolicy
  class Scope < ApplicationPolicy::Scope
    def resolve
      classrooms = ClassroomFeedPolicy::ReadScope.new(user, Classroom.all).resolve
      posts = scope.where(classroom_id: classrooms.select(:id))
      case user
      when Student
        # Match the current teacher in SQL, including when serving a later page or an inbox.
        teachers = User.active_accounts.where(teacher: true, global_admin: false, suspended_at: nil)
        teacher_id = classrooms.where(teacher_id: teachers.select(:id))
                               .where("classrooms.id = classroom_jjaeks.classroom_id").select(:teacher_id)
        sent = posts.where(student_id: user.id, target_user_id: teacher_id)
        received = posts.where(target_student_id: user.id, user_id: teacher_id)
        posts.public_posts.or(sent).or(received)
      when User
        return posts.public_posts if user.global_admin?

        sent = posts.where(user_id: user.id).where.not(target_student_id: nil)
        posts.public_posts.or(sent).or(posts.where(target_user_id: user.id))
      else
        posts
      end
    end
  end

  def show?
    return !record.private_post? if classroom_access.investigate?

    classroom_access.show? && (!record.private_post? || private_participant?)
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
    create? && (!record.private_post? || (private_participant? && record.conversation_student.active?))
  end

  private

  def private_participant?
    return false unless record.conversation_teacher_id == record.classroom.teacher_id

    case user
    when User then user.id == record.conversation_teacher_id
    when Student
      teacher = record.classroom.teacher
      user == record.conversation_student && teacher.eligible_teacher?
    else false
    end
  end

  def classroom_access
    ClassroomFeedPolicy.new(user, record.classroom)
  end
end
