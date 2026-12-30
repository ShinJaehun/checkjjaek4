class ClassroomContentModerationPolicy < ApplicationPolicy
  # The caller supplies the public inventory scope for an authorized classroom manager.
  class OriginalContentScope < ApplicationPolicy::Scope
    def resolve
      return scope if user.global_admin?

      classroom_hides = ModerationAction.from(ModerationAction.current_hide_scope(scope.klass.name), :current_hides)
        .where(current_hides: { moderation_authority: "classroom" }).select("current_hides.target_id")
      scope.where(hidden_at: nil).or(scope.where(user_id: user.id)).or(scope.where(id: classroom_hides))
    end
  end

  def view_original_content?
    return false unless ClassroomJjaekPolicy.new(user, post).show?
    return true if !record.hidden? || record.authored_by?(user)

    authorities = moderation_scope
    return false unless authorities
    return true if authorities.include?("platform")

    hide = block_given? ? yield : ModerationAction.current_hide_for(record)
    hide&.classroom_authority? || false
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
