class ClassroomContentModerationPolicy < ApplicationPolicy
  def view_original_content?
    return false unless ClassroomJjaekPolicy.new(user, post).show?

    !record.hidden? || record.authored_by?(user) || view_history?
  end

  def view_history?
    moderation_scope.present?
  end

  def moderation_scope
    return if post.private_post? || record.authored_by?(user)
    return ModerationAction::CLASSROOM_MODERATION_AUTHORITIES if classroom_access.investigate?
    [ "classroom" ] if user.is_a?(User) && classroom_access.show?
  end

  def authority
    return if post.private_post? || record.authored_by?(user) || deleted_target?
    return "platform" if classroom_access.investigate?
    "classroom" if user.is_a?(User) && classroom_access.create?
  end

  def hide?
    !record.hidden? && authority.present?
  end

  def restore?
    return false unless record.hidden? && authority.present?

    hide = block_given? ? yield : ModerationAction.current_hide_for(record)
    hide.present? && (hide.classroom_authority? || (hide.platform_authority? && authority == "platform"))
  end

  private

  def post
    record.is_a?(ClassroomComment) ? record.classroom_jjaek : record
  end

  def deleted_target?
    record.is_a?(ClassroomJjaek) && record.deleted?
  end

  def classroom_access
    @classroom_access ||= ClassroomFeedPolicy.new(user, post.classroom)
  end
end
