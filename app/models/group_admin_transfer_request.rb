class GroupAdminTransferRequest < ApplicationRecord
  class StaleAction < StandardError; end

  PUBLIC_CANCELLATION_REASON_CATEGORIES = {
    "target_membership_left" => "membership",
    "target_membership_removed" => "membership",
    "target_membership_banned" => "membership",
    "target_activity_suspended" => "membership",
    "target_account_suspended" => "account",
    "target_account_withdrawn" => "account",
    "requester_account_suspended" => "account",
    "requester_account_withdrawn" => "account",
    "admin_changed" => "admin",
    "group_operation_suspended" => "operation",
    "group_operations_closed" => "operation"
  }.freeze

  enum :status, { pending: 0, accepted: 1, rejected: 2, cancelled: 3 }, validate: true
  enum :cancellation_reason, {
    target_membership_left: "target_membership_left",
    target_membership_removed: "target_membership_removed",
    target_membership_banned: "target_membership_banned",
    target_activity_suspended: "target_activity_suspended",
    target_account_suspended: "target_account_suspended",
    target_account_withdrawn: "target_account_withdrawn",
    requester_account_suspended: "requester_account_suspended",
    requester_account_withdrawn: "requester_account_withdrawn",
    admin_changed: "admin_changed",
    group_operation_suspended: "group_operation_suspended",
    group_operations_closed: "group_operations_closed"
  }, validate: { allow_nil: true }

  belongs_to :group, inverse_of: :admin_transfer_requests
  belongs_to :requester, class_name: "User"
  belongs_to :target, class_name: "User"
  belongs_to :processed_by, class_name: "User", optional: true
  has_many :events, class_name: "GroupAdminTransferEvent", foreign_key: :admin_transfer_request_id,
    inverse_of: :admin_transfer_request

  attr_readonly :group_id, :requester_id, :target_id, :admin_transfer_version
  validates :admin_transfer_version, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :must_start_pending, on: :create
  validate :must_be_pending_to_process, on: :update
  before_destroy { throw :abort }

  scope :involving, ->(user) { where(requester: user).or(where(target: user)) }

  # The caller holds the Group lock in the transaction that changes eligibility.
  def self.cancel_pending!(reason:, actor:, authority:)
    pending.lock.each do |request|
      request.record_resolution!(:cancelled, actor:, authority:, cancellation_reason: reason)
    end
  end

  # The account service holds the affected User lock before this acquires Group locks.
  def self.cancel_pending_for_account!(user, actor:, change:)
    requests = pending.involving(user)
    groups = Group.where(id: requests.select(:group_id)).order(:id).lock.to_a
    if change == :withdrawn
      # Withdrawal deletes these memberships later in the same transaction.
      GroupMembership.where(group: groups, user:).order(:id).lock.load
    end
    groups.each do |group|
      authority = if actor.global_admin?
        :platform
      elsif group.group_admin?(actor)
        :group_admin
      else
        :member
      end
      requests.where(group:, target: user).cancel_pending!(reason: "target_account_#{change}", actor:, authority:)
      requests.where(group:, requester: user).cancel_pending!(reason: "requester_account_#{change}", actor:, authority:)
    end
  end

  def automatically_cancelled?
    cancelled? && cancellation_reason.present?
  end

  def public_cancellation_reason_category
    PUBLIC_CANCELLATION_REASON_CATEGORIES[cancellation_reason]
  end

  def reject!(by:)
    resolve_by_participant!(:rejected, actor: by, authority: :member)
  end

  def cancel!(by:)
    resolve_by_participant!(:cancelled, actor: by, authority: :group_admin)
  end

  # The caller authorizes the transition under the request lock.
  def record_resolution!(status, actor:, authority:, cancellation_reason: nil)
    now = Time.current
    update!(status:, processed_by: actor, processed_at: now, cancellation_reason:)
    event_type = automatically_cancelled? ? :automatically_cancelled : status
    event = events.create!(event_type:, actor:, authority:, created_at: now)
    Notifications::GroupAdminTransferNotifier.schedule(event:)
    self
  end

  private

  def resolve_by_participant!(status, actor:, authority:)
    raise Pundit::NotAuthorizedError unless actor.is_a?(User) && actor.persisted?

    actor.with_lock("FOR NO KEY UPDATE", requires_new: true) do
      group.with_lock do
        with_lock do
          participant_id = status == :rejected ? target_id : requester_id
          raise Pundit::NotAuthorizedError unless actor.id == participant_id && actor.moderation_status == :active
          raise StaleAction unless pending? && group.group_admin_id == requester_id &&
            group.admin_transfer_version == admin_transfer_version

          record_resolution!(status, actor:, authority:)
        end
      end
    end
  end

  def must_start_pending
    errors.add(:status, :invalid) unless pending?
  end

  def must_be_pending_to_process
    errors.add(:status, :invalid) unless status_in_database == "pending" && !pending?
  end
end
