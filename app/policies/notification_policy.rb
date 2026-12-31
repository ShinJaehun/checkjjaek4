class NotificationPolicy < ApplicationPolicy
  def index?
    user.present?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      inbox = case user
      when Student then scope.where(recipient_student_id: user.id)
      when User then scope.where(recipient_id: user.id)
      else return scope.none
      end

      classroom_content = readable_classroom_content(inbox)
      if user.is_a?(Student)
        return classroom_content.or(inbox.where(action: Notification::CLASSROOM_MODERATION_ACTIONS))
      end

      inbox.where.not(action: Notification::CLASSROOM_PRIVATE_ACTIONS).or(classroom_content)
    end

    private

    def readable_classroom_content(inbox)
      posts = ClassroomJjaekPolicy::Scope.new(user, ClassroomJjaek.all).resolve
      private_posts = posts.where.not(target_user_id: nil).or(posts.where.not(target_student_id: nil))
      comments = ClassroomComment.where(classroom_jjaek_id: private_posts.select(:id))

      inbox.where(action: :classroom_private_jjaek_created, notifiable_type: "ClassroomJjaek",
                  notifiable_id: private_posts.where(deleted_at: nil).select(:id))
           .or(inbox.where(action: :classroom_private_comment_created, notifiable_type: "ClassroomComment",
                           notifiable_id: comments.select(:id)))
    end
  end
end
