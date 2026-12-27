class UserPolicy < ApplicationPolicy
  class SearchScope < ApplicationPolicy::Scope
    def resolve
      user.present? && !user.global_admin? ? scope.active_accounts.where(global_admin: false) : scope.none
    end
  end

  class AdminInventoryScope < Scope
    def resolve
      user&.global_admin? ? scope.all : scope.none
    end
  end

  def view_admin_inventory?
    user.present? && user.global_admin?
  end

  def update_profile_settings?
    user.present? && user == record && !user.global_admin?
  end

  def manage_teacher_qualification?
    user&.global_admin? && user.active_account? && !user.suspended? &&
      (record.teacher? || (!record.global_admin? && record.moderation_status == :active))
  end

  def show?
    user.present? && (!record.global_admin? || user.global_admin?)
  end

  def suspend?
    user&.global_admin? && record != user && !record.global_admin? && !record.withdrawn? && !record.suspended?
  end

  def restore?
    user&.global_admin? && record != user && !record.global_admin? && !record.withdrawn? && record.suspended?
  end

  def show_library?
    %i[self book_friend].include?(profile_access_level)
  end

  def follow?
    unfollow? && !record.global_admin? && record.allows_new_followers?
  end

  def unfollow?
    user.present? && !user.global_admin? && user.active_account? && record.active_account? && record != user
  end

  def manage_relationships?
    user.present? && !user.global_admin? && record == user
  end

  def view_personal_content_history?
    user.present? && !user.global_admin? && record == user
  end

  def show_bookshelf?
    show_profile_bookshelf?
  end

  def write_jjaek?
    write_profile_jjaek?
  end

  def profile_access_level
    return :none unless user.present?
    return :none if user.global_admin? || record.global_admin?
    return :self if record == user
    return :book_friend if user.book_friend?(record)
    return :following if user.follows?(record)

    :none
  end

  def show_profile_bookshelf?
    user.present? && !record.global_admin?
  end

  def show_profile_bookshelf_status?
    operational_profile_read? || %i[self book_friend].include?(profile_access_level)
  end

  def show_profile_jjaeks?
    # 로그인 사용자면 항상 섹션은 보이게 하고, 실제 범위는 scope에서 제어한다.
    user.present? && !record.global_admin?
  end

  def write_profile_jjaek?
    record.active_account? && profile_access_level == :book_friend
  end

  private

  def operational_profile_read?
    user&.global_admin?
  end
end
