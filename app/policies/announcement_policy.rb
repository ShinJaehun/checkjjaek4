class AnnouncementPolicy < ApplicationPolicy
  def self.active_reader?(user)
    user.present? && user.active_account? && !user.suspended?
  end

  def index?
    self.class.active_reader?(user) &&
      (record.group.nil? || GroupPolicy.new(user, record.group).read_announcements?)
  end

  def show?
    record.published? && index?
  end

  def manage?
    return false unless self.class.active_reader?(user)
    return user.global_admin? unless record.group

    GroupPolicy.new(user, record.group).manage_announcements?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless AnnouncementPolicy.active_reader?(user)

      announcements = scope.published
      group_ids = GroupPolicy::AnnouncementScope.new(user, Group).resolve.select(:id)
      announcements.where(group_id: nil).or(announcements.where(group_id: group_ids))
    end
  end
end
