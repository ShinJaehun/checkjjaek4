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
    announcement_published: 37,
    classroom_opening_requested: 38,
    classroom_opening_approved: 39,
    classroom_opening_rejected: 40,
    classroom_opening_cancelled: 41,
    classroom_operation_suspended: 42,
    classroom_operation_restored: 43,
    classroom_operations_closed: 44,
    classroom_automatically_closed: 45,
    classroom_private_jjaek_created: 46,
    classroom_private_comment_created: 47,
    classroom_jjaek_hidden: 48,
    classroom_jjaek_restored: 49,
    classroom_comment_hidden: 50,
    classroom_comment_restored: 51,
    classroom_transfer_requested: 52,
    classroom_transfer_completed: 53,
    classroom_transfer_rejected: 54,
    classroom_transfer_cancelled: 55,
    classroom_transfer_auto_cancelled: 56,
    classroom_operation_restoration_requested: 57,
    group_admin_transfer_requested: 58,
    group_admin_transfer_completed: 59,
    group_admin_transfer_rejected: 60,
    group_admin_transfer_cancelled: 61,
    group_admin_transfer_auto_cancelled: 62
  }, validate: true

  PERSONAL_INTERACTION_ACTIONS = %w[
    book_friendship_requested book_friendship_accepted profile_jjaek_created comment_created requote_created
  ].freeze
  CLASSROOM_PRIVATE_ACTIONS = %i[classroom_private_jjaek_created classroom_private_comment_created].freeze
  CLASSROOM_MODERATION_ACTIONS = %w[
    classroom_jjaek_hidden classroom_jjaek_restored classroom_comment_hidden classroom_comment_restored
  ].freeze

  belongs_to :recipient, class_name: "User", inverse_of: :received_notifications, optional: true
  belongs_to :actor, class_name: "User", inverse_of: :sent_notifications, optional: true
  belongs_to :recipient_student, class_name: "Student", optional: true
  belongs_to :actor_student, class_name: "Student", optional: true
  belongs_to :notifiable, polymorphic: true

  validates :action, presence: true
  validate :validate_participants
  validates :notifiable_id, uniqueness: {
    scope: %i[recipient_id recipient_student_id actor_id actor_student_id action notifiable_type],
    message: :taken
  }

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc, id: :desc) }

  def self.notify_book_friendship_requested(book_friendship)
    notify_once_best_effort(
      recipient: book_friendship.addressee,
      actor: book_friendship.requester,
      action: :book_friendship_requested,
      notifiable: book_friendship,
      log_context: "Book friendship"
    )
  end

  def self.notify_once_for_active_accounts(recipient:, actor:, action:, notifiable:)
    return if recipient == actor

    User.with_relationship_locks(actor, recipient) do
      if actor.active_account? && recipient.active_account?
        persist_once(recipient:, actor:, action:, notifiable:)
      end
    end
  end

  def self.notify_book_friendship_accepted(book_friendship)
    notify_once_best_effort(
      recipient: book_friendship.requester,
      actor: book_friendship.addressee,
      action: :book_friendship_accepted,
      notifiable: book_friendship,
      log_context: "Book friendship"
    )
  end

  def self.notify_profile_jjaek_created(jjaek)
    return unless jjaek.target_user.present?
    return unless JjaekPolicy.new(jjaek.target_user, jjaek).show?

    notify_once_best_effort(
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

    notify_once_best_effort(recipient:, actor: comment.user, action: :comment_created, notifiable: comment)
  end

  def self.notify_requote_created(requote)
    return unless requote.quoted_jjaek.present?

    recipient = requote.quoted_jjaek.user
    return unless JjaekPolicy.new(recipient, requote.quoted_jjaek).visible_content?
    return unless JjaekPolicy.new(recipient, requote).visible_content?

    notify_once_best_effort(
      recipient:,
      actor: requote.user,
      action: :requote_created,
      notifiable: requote
    )
  end

  def self.notify_once(recipient:, actor:, action:, notifiable:)
    return if recipient == actor

    if PERSONAL_INTERACTION_ACTIONS.include?(action.to_s)
      # Withdrawal also removes these notifications from the sender's outbox.
      return notify_once_for_active_accounts(recipient:, actor:, action:, notifiable:)
    end

    if recipient.is_a?(User)
      # Serialize delivery with withdrawal and its inbox cleanup.
      recipient.with_lock("FOR NO KEY UPDATE") do
        persist_once(recipient:, actor:, action:, notifiable:) if recipient.active_account?
      end
    else
      persist_once(recipient:, actor:, action:, notifiable:)
    end
  end

  def self.persist_once(recipient:, actor:, action:, notifiable:)
    find_or_create_by!(
      recipient: (recipient unless recipient.is_a?(Student)),
      recipient_student: (recipient if recipient.is_a?(Student)),
      actor: (actor unless actor.is_a?(Student)),
      actor_student: (actor if actor.is_a?(Student)),
      action:,
      notifiable:
    )
  end
  private_class_method :persist_once

  def self.schedule_classroom_private_content(content)
    jjaek = content.is_a?(ClassroomComment) ? content.classroom_jjaek : content
    return unless jjaek.private_post?

    actor = content.author
    return unless ClassroomJjaekPolicy.new(actor, jjaek).interact?

    recipient = jjaek.authored_by?(actor) ? jjaek.recipient : jjaek.author
    return unless ClassroomJjaekPolicy.new(recipient, jjaek).show?

    action = content.is_a?(ClassroomComment) ? :classroom_private_comment_created : :classroom_private_jjaek_created
    teacher = actor.is_a?(User) ? actor : recipient
    classroom = jjaek.classroom
    ActiveRecord.after_all_transactions_commit do
      teacher.with_lock("FOR NO KEY UPDATE") do
        classroom.with_lock do
          next unless classroom.teacher_id == teacher.id && classroom.teacher_assignment_version == jjaek.teacher_assignment_version

          notify_once_best_effort(recipient:, actor:, action:, notifiable: content)
        end
      end
    end
  end

  def self.notify_once_best_effort(recipient:, actor:, action:, notifiable:, log_context: "Content")
    transaction(requires_new: true) { notify_once(recipient:, actor:, action:, notifiable:) }
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved, ActiveRecord::StatementInvalid => error
    Rails.logger.error("#{log_context} notification persistence failed action=#{action} notifiable_id=#{notifiable.id} error=#{error.class}")
    nil
  end
  private_class_method :notify_once_best_effort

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

  def group_admin_transfer_workflow?
    notifiable_type == "GroupAdminTransferEvent" && action.in?(%w[
      group_admin_transfer_requested group_admin_transfer_completed group_admin_transfer_rejected
      group_admin_transfer_cancelled group_admin_transfer_auto_cancelled
    ])
  end

  def classroom_lifecycle?
    notifiable_type == "ClassroomLifecycleEvent"
  end

  def classroom_transfer_workflow?
    classroom_lifecycle? && action.in?(%w[
      classroom_transfer_requested classroom_transfer_completed classroom_transfer_rejected
      classroom_transfer_cancelled classroom_transfer_auto_cancelled classroom_operation_restoration_requested
    ])
  end

  def classroom_private_content?
    classroom_private_jjaek_created? || classroom_private_comment_created?
  end

  def classroom_moderation?
    CLASSROOM_MODERATION_ACTIONS.include?(action)
  end

  def sender
    actor_student || actor
  end

  def show_actor_avatar?
    return group_opening_requested? || group_reactivation_requested? if group_lifecycle?

    !announcement_published? && !moderation? && !classroom_lifecycle? && !group_admin_transfer_workflow? &&
      !group_membership_approved? && !group_membership_request_rejected? &&
      !group_membership_removed?
  end

  private

  def actorless_system_notification?
    (classroom_lifecycle? && (classroom_automatically_closed? || classroom_transfer_auto_cancelled?)) ||
      (group_admin_transfer_workflow? && group_admin_transfer_auto_cancelled?)
  end

  def validate_participants
    if recipient.present? == recipient_student.present? || (recipient_id.present? && recipient_student_id.present?)
      errors.add(:recipient, :invalid)
    end

    if actorless_system_notification?
      errors.add(:actor, :invalid) if actor || actor_student || actor_id || actor_student_id
    elsif actor.present? == actor_student.present? || (actor_id.present? && actor_student_id.present?)
      errors.add(:actor, :invalid)
    end

    announcement_delivery = announcement_published? && notifiable_type == "Announcement"
    if (actor_student && actor_student == recipient_student) || (actor && actor == recipient && !announcement_delivery)
      errors.add(:actor, :invalid)
    end
  end
end
