class Group < ApplicationRecord
  USER_CREATABLE_TYPES = %w[public_group approval_group private_group].freeze
  BRAND_COLORS = {
    "stone" => "#78716c", "red" => "#dc2626", "orange" => "#ea580c", "amber" => "#d97706",
    "emerald" => "#059669", "teal" => "#0d9488", "blue" => "#2563eb", "violet" => "#7c3aed"
  }.freeze
  IMAGE_NAMES = %w[profile_image cover_image].freeze
  MAX_IMAGE_SIZE = 5.megabytes
  SUSPENSION_REASONS = %w[
    repeated_policy_violations
    facilitating_violations
    harassment_or_targeting
    spam_or_manipulation
    deceptive_operation
    other
  ].freeze

  def self.suspension_reason_label(reason)
    return reason unless SUSPENSION_REASONS.include?(reason)

    I18n.t("groups.operation_suspension_reasons.#{reason}")
  end

  enum :group_type,
       { public_group: 0, approval_group: 1, private_group: 2 },
       default: :public_group,
       validate: true
  enum :lifecycle_status,
       { pending_approval: 0, active: 1, inactive: 2, rejected: 3, cancelled: 4 },
       default: :pending_approval,
       validate: true

  belongs_to :group_admin, class_name: "User", inverse_of: :administered_groups
  has_many :group_memberships, dependent: :destroy
  has_many :group_membership_removals, dependent: :destroy
  has_many :group_membership_events, dependent: :delete_all
  has_many :admin_transfer_requests, class_name: "GroupAdminTransferRequest", dependent: :delete_all, inverse_of: :group
  has_many :group_member_bans, dependent: :destroy
  has_many :group_list_hidings, dependent: :delete_all
  has_many :active_group_memberships, -> { active }, class_name: "GroupMembership"
  has_many :members, through: :active_group_memberships, source: :user
  has_many :announcements, dependent: :restrict_with_error
  has_many :jjaeks, dependent: :restrict_with_error
  has_one_attached :profile_image, dependent: false
  has_one_attached :cover_image, dependent: false
  has_many :lifecycle_events,
           -> { order(:created_at, :id) },
           class_name: "GroupLifecycleEvent",
           dependent: :destroy,
           inverse_of: :group

  validates :name, presence: true
  validates :brand_color, inclusion: { in: BRAND_COLORS.keys }, allow_nil: true
  validates :application_purpose, length: { maximum: 500 }, allow_nil: true
  validates :closure_reason, length: { maximum: 500 }, allow_nil: true
  validate :application_purpose_must_be_present_for_new_application
  validate :existing_application_purpose_cannot_be_removed
  validate :closure_reason_must_be_present_when_closing
  validate :lifecycle_status_transition_must_be_valid
  validate :branding_images_must_be_valid
  validate :group_admin_must_be_a_member_account, if: :will_save_change_to_group_admin_id?

  before_destroy :remember_branding_image_blobs, prepend: true
  after_destroy_commit :purge_branding_image_blobs

  after_create :create_group_admin_membership!
  after_update :restore_eligible_list_entries, if: -> { saved_change_to_lifecycle_status? || saved_change_to_operation_suspended_at? }

  scope :pending_opening_applications, -> { pending_approval.where(closed_at: nil) }
  scope :ended_applications, -> { where(lifecycle_status: %i[rejected cancelled]) }

  def effective_brand_color
    BRAND_COLORS.key?(brand_color) ? brand_color : BRAND_COLORS.keys[id.to_i % BRAND_COLORS.size]
  end

  def brand_color_hex
    BRAND_COLORS.fetch(effective_brand_color)
  end

  def pending_opening_application?
    pending_approval? && closed_at.nil?
  end

  def pending_reactivation_request?
    pending_approval? && closed_at.present?
  end

  def application_ended?
    rejected? || cancelled?
  end

  def to_param
    return unless persisted?

    slug = name.to_s.downcase.gsub(/[^\p{L}\p{N}]+/u, "-").gsub(/\A-+|-+\z/, "")
    slug.present? ? "#{id}-#{slug}" : id.to_s
  end

  def active_member?(user)
    user.present? && !user.global_admin? && group_memberships.active.exists?(user: user)
  end

  def activity_allowed_for?(user)
    active? && operation_active? && user.present? && !user.global_admin? && !member_banned?(user) &&
      group_memberships.active.where(user:).moderation_status_normal.exists?
  end

  def operation_suspended?
    operation_suspended_at.present?
  end

  def operation_active?
    !operation_suspended? && !application_ended?
  end

  def current_operation_suspension_action
    ModerationAction.current_group_operation_suspension_for(self)
  end

  def group_admin?(user)
    user.present? && !user.global_admin? && group_admin_id == user.id
  end

  def eligible_admin_transfer_target?(user)
    user&.active_account? && !user.global_admin? && user.id != group_admin_id
  end

  def can_request_admin_transfer?(user)
    active? && operation_active? && group_admin?(user) && user.moderation_status == :active
  end

  def internal_admin_transfer_candidates
    active_group_memberships.moderation_status_normal.joins(:user)
      .merge(User.active_accounts.where(global_admin: false, suspended_at: nil))
      .where.not(user_id: group_admin_id)
      .where.not(user_id: group_member_bans.select(:user_id))
  end

  def eligible_internal_admin_transfer_target?(user, membership:)
    user.present? && membership&.user_id == user.id && internal_admin_transfer_candidates.exists?(id: membership.id)
  end

  def member_banned?(user)
    user.present? && group_member_bans.exists?(user:)
  end

  def transfer_admin_to!(new_admin, by:)
    with_admin_transfer_locks(new_admin, by:) do |previous_admin, actor, target, target_membership|
      valid_transfer = previous_admin.present? && operation_active? && (active? || inactive?) &&
        admin_transfer_actor?(actor) && eligible_admin_transfer_target?(target) &&
        target_membership&.moderation_status_normal?

      unless valid_transfer
        errors.add(:group_admin, :invalid_admin_transfer)
        raise ActiveRecord::RecordInvalid.new(self)
      end

      admin_transfer_requests.cancel_pending!(reason: :admin_changed, actor:,
        authority: actor.global_admin? ? :platform : :group_admin)
      revoked_event, granted_event = record_admin_transfer!(target, previous_admin:, actor:)
      Notifications::GroupLifecycleNotifier.schedule(event: revoked_event, recipient_ids: [ previous_admin.id ])
      Notifications::GroupLifecycleNotifier.schedule(event: granted_event, recipient_ids: [ target.id ])
      granted_event
    end
  end

  def accept_admin_transfer!(request, by:)
    unless request.is_a?(GroupAdminTransferRequest) && request.persisted? && request.group_id == id &&
        by.is_a?(User) && by.persisted? && by.id == request.target_id
      raise Pundit::NotAuthorizedError
    end

    with_admin_transfer_locks(request.target, by:) do |previous_admin, actor, target, target_membership|
      request.with_lock do
        unless request.pending? && request.requester_id == previous_admin&.id &&
            request.admin_transfer_version == admin_transfer_version
          raise GroupAdminTransferRequest::StaleAction
        end
        unless target && actor&.id == request.target_id && can_request_admin_transfer?(previous_admin) &&
            eligible_internal_admin_transfer_target?(target, membership: target_membership)
          raise Pundit::NotAuthorizedError
        end

        # Internal acceptance keeps the role audits and uses its own workflow for delivery.
        record_admin_transfer!(target, previous_admin:, actor:, request:)
        request.record_resolution!(:accepted, actor:, authority: :member)
      end
    end
  end

  def cancel_pending_application_for_withdrawal!
    safe_memberships = group_memberships.where.not(user_id: group_admin_id).none? &&
      group_memberships.active.where(user_id: group_admin_id).exists?
    safe_events = lifecycle_events.where.not(event_type: :opening_requested).none? &&
      lifecycle_events.opening_requested.count <= 1

    unless pending_approval? && closed_at.nil? && !jjaeks.exists? && safe_memberships && safe_events
      errors.add(:base, :invalid)
      raise ActiveRecord::RecordInvalid.new(self)
    end

    destroy!
  end

  def cancel_reactivation_for_withdrawal!
    unless pending_approval? && closed_at.present?
      errors.add(:base, :invalid)
      raise ActiveRecord::RecordInvalid.new(self)
    end

    @cancelling_reactivation_for_withdrawal = true
    update!(lifecycle_status: :inactive)
  ensure
    @cancelling_reactivation_for_withdrawal = false
  end

  private

  def group_admin_must_be_a_member_account
    errors.add(:group_admin, :invalid) if group_admin&.global_admin?
  end

  def branding_images_must_be_valid
    IMAGE_NAMES.each do |name|
      next unless attachment_changes[name]

      image = public_send(name)
      next unless image.attached?

      blob = image.blob
      unless blob.content_type == "image/webp" && blob.metadata["group_image"] == true &&
          blob.metadata["group_id"] == id && blob.metadata["group_image_kind"] == name
        errors.add(name, :invalid_format, message: I18n.t("groups.branding.invalid_format"))
      end
      errors.add(name, :too_large, message: I18n.t("groups.branding.too_large")) if blob.byte_size > MAX_IMAGE_SIZE
    end
  end

  def remember_branding_image_blobs
    @branding_image_blob_ids = IMAGE_NAMES.filter_map { |name| public_send("#{name}_attachment")&.blob_id }
  end

  def purge_branding_image_blobs
    Array(@branding_image_blob_ids).each { |id| PurgeGroupImageJob.enqueue_cleanup(id) }
  end

  def restore_eligible_list_entries
    GroupListHiding.restore_eligible_for!(group_id: id)
  end

  def admin_transfer_actor?(actor)
    actor&.active_account? && !actor.suspended? && (group_admin?(actor) || actor.global_admin?)
  end

  def with_admin_transfer_locks(new_admin, by:)
    transaction(requires_new: true) do
      user_ids = [ group_admin_id, new_admin&.id, by&.id ].compact
      # Lock the users referenced by the transfer and its events before Group and membership rows.
      users = User.where(id: user_ids).order(:id).lock("FOR NO KEY UPDATE").index_by(&:id)
      with_lock do
        # A concurrent transfer may have installed an admin outside the locked set.
        previous_admin = users[group_admin_id]
        actor = users[by&.id]
        target = users[new_admin&.id]
        target_membership = target && group_memberships.active.lock.find_by(user: target)
        yield previous_admin, actor, target, target_membership
      end
    end
  end

  def record_admin_transfer!(target, previous_admin:, actor:, request: nil)
    update!(group_admin: target, admin_transfer_version: admin_transfer_version + 1)
    revoked_event = group_membership_events.create!(user: previous_admin, actor:, event_type: :admin_role_revoked,
      admin_transfer_request: request)
    granted_event = group_membership_events.create!(user: target, actor:, event_type: :admin_role_granted,
      admin_transfer_request: request)
    [ revoked_event, granted_event ]
  end

  def application_purpose_must_be_present_for_new_application
    return unless new_record? && pending_approval? && application_purpose.blank?

    errors.add(:application_purpose, :blank)
  end

  def existing_application_purpose_cannot_be_removed
    return unless persisted? && will_save_change_to_application_purpose?
    return unless application_purpose_in_database.present? && application_purpose.blank?

    errors.add(:application_purpose, :blank)
  end

  def closure_reason_must_be_present_when_closing
    return unless will_save_change_to_lifecycle_status? && inactive? && closure_reason.blank?
    return if ending_reactivation_request?
    return if cancelling_reactivation_for_withdrawal?

    errors.add(:closure_reason, :blank)
  end

  def lifecycle_status_transition_must_be_valid
    return unless persisted? && will_save_change_to_lifecycle_status?
    if lifecycle_status_in_database == "pending_approval" && closed_at_in_database.nil? && closed_at.nil? && application_ended?
      return
    end
    return if lifecycle_status_change_to_be_saved.in?([
      %w[pending_approval active],
      %w[active inactive],
      %w[inactive pending_approval]
    ])
    return if ending_reactivation_request?
    return if cancelling_reactivation_for_withdrawal?

    errors.add(:lifecycle_status, :invalid_transition)
  end

  def ending_reactivation_request?
    lifecycle_status_in_database == "pending_approval" && inactive? && closed_at_in_database.present? &&
      !will_save_change_to_closed_at? && !will_save_change_to_closure_reason?
  end

  def create_group_admin_membership!
    group_memberships.create!(user: group_admin, status: :active)
    group_membership_events.create!(user: group_admin, actor: group_admin, event_type: :joined)
  end

  def cancelling_reactivation_for_withdrawal?
    @cancelling_reactivation_for_withdrawal == true
  end
end
