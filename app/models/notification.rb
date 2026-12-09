class Notification < ApplicationRecord
  enum :action, {
    book_friendship_requested: 0,
    profile_jjaek_created: 1,
    comment_created: 2,
    requote_created: 3,
    user_account_suspended: 4,
    user_account_restored: 5,
    group_operation_suspended: 6,
    group_operation_restored: 7,
    jjaek_hidden: 8,
    jjaek_restored: 9,
    comment_hidden: 10,
    comment_restored: 11,
    group_member_activity_suspended: 12,
    group_member_activity_restored: 13,
    group_opening_requested: 14,
    group_opening_approved: 15,
    group_operations_closed: 16,
    group_reactivation_requested: 17,
    group_reactivation_approved: 18,
    group_admin_role_revoked: 19,
    group_admin_role_granted: 20,
    group_membership_requested_to_join: 21,
    group_membership_approved: 22,
    group_membership_request_rejected: 23,
    group_membership_invited: 24,
    group_membership_invitation_accepted: 25,
    group_membership_invitation_declined: 26,
    group_membership_invitation_revoked: 27,
    group_membership_join_request_cancelled: 28,
    group_membership_removed: 29,
    group_member_banned: 30,
    group_member_unbanned: 31,
    book_friendship_accepted: 32,
    group_opening_rejected: 33,
    group_opening_cancelled: 34,
    group_reactivation_rejected: 35,
    group_reactivation_withdrawn: 36,
    announcement_published: 37
  }, validate: true

  belongs_to :recipient, class_name: "User", inverse_of: :received_notifications
  belongs_to :actor, class_name: "User", inverse_of: :sent_notifications
  belongs_to :notifiable, polymorphic: true

  validates :action, presence: true
  validates :notifiable_id, uniqueness: {
    scope: %i[recipient_id actor_id action notifiable_type],
    message: :taken
  }

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }

  after_create_commit :broadcast_badge

  def self.broadcast_badge_to(recipient)
    unread_count = recipient.received_notifications.unread.count
    Turbo::StreamsChannel.broadcast_update_to(
      recipient, :notifications,
      target: "notification-badge-container",
      partial: "shared/notification_badge",
      locals: { unread_count: }
    )
  rescue StandardError => error
    Rails.logger.error("Notification badge broadcast failed: #{error.class}: #{error.message}")
  end

  def self.notify_book_friendship_requested(book_friendship)
    notify_once_for_active_accounts(
      recipient: book_friendship.addressee,
      actor: book_friendship.requester,
      action: :book_friendship_requested,
      notifiable: book_friendship
    )
  end

  def self.notify_once_for_active_accounts(recipient:, actor:, action:, notifiable:)
    User.with_relationship_locks(actor, recipient) do
      if actor.active_account? && recipient.active_account?
        notify_once(recipient:, actor:, action:, notifiable:)
      end
    end
  end

  def self.notify_book_friendship_accepted(book_friendship)
    notify_once(
      recipient: book_friendship.requester,
      actor: book_friendship.addressee,
      action: :book_friendship_accepted,
      notifiable: book_friendship
    )
  end

  def self.notify_profile_jjaek_created(jjaek)
    return unless jjaek.target_user.present?
    return unless JjaekPolicy.new(jjaek.target_user, jjaek).show?

    notify_once(
      recipient: jjaek.target_user,
      actor: jjaek.user,
      action: :profile_jjaek_created,
      notifiable: jjaek
    )
  end

  def self.notify_comment_created(comment)
    jjaek = comment.jjaek
    recipient = jjaek.user
    if jjaek.profile_conversation?
      return unless comment.user_id.in?([ jjaek.user_id, jjaek.target_user_id ])

      recipient = comment.user_id == jjaek.user_id ? jjaek.target_user : jjaek.user
    end
    return unless JjaekPolicy.new(recipient, jjaek).show?

    actor = comment.user
    begin
      notify_once(recipient:, actor:, action: :comment_created, notifiable: comment)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::StatementInvalid => error
      Rails.logger.error("Comment notification persistence failed comment_id=#{comment.id} error=#{error.class}")
    end
  end

  def self.notify_requote_created(requote)
    return unless requote.quoted_jjaek.present?

    recipient = requote.quoted_jjaek.user
    return unless JjaekPolicy.new(recipient, requote.quoted_jjaek).visible_for_interaction?
    return unless JjaekPolicy.new(recipient, requote).visible_for_interaction?

    notify_once(
      recipient:,
      actor: requote.user,
      action: :requote_created,
      notifiable: requote
    )
  end

  def self.notify_once(recipient:, actor:, action:, notifiable:)
    return if recipient == actor

    find_or_create_by!(
      recipient:,
      actor:,
      action:,
      notifiable:
    )
  end

  def unread?
    read_at.nil?
  end

  def moderation?
    notifiable_type == "ModerationAction"
  end

  def group_lifecycle?
    action.in?(%w[
      group_opening_requested group_opening_approved group_operations_closed
      group_opening_rejected group_opening_cancelled
      group_reactivation_requested group_reactivation_approved
      group_reactivation_rejected group_reactivation_withdrawn
      group_admin_role_revoked group_admin_role_granted
    ])
  end

  def group_membership_workflow?
    action.in?(%w[
      group_membership_requested_to_join group_membership_approved
      group_membership_request_rejected group_membership_invited
      group_membership_invitation_accepted group_membership_invitation_declined
      group_membership_invitation_revoked group_membership_join_request_cancelled
      group_membership_removed
    ])
  end

  def show_actor_avatar?
    !announcement_published? && !moderation? && !group_lifecycle? &&
      !group_membership_approved? && !group_membership_request_rejected? &&
      !group_membership_removed?
  end

  private

  def broadcast_badge
    self.class.broadcast_badge_to(recipient)
  end
end
