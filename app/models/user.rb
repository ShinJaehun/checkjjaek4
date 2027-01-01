require "image_processing/vips"

class User < ApplicationRecord
  TERMS_VERSION = "2026-10-31"
  HANDLE_FORMAT = /\A[a-z][a-z0-9_]{2,29}\z/
  RESERVED_HANDLES = %w[admin account books groups jjaeks users settings sign_in sign_out sign_up].freeze
  DEFAULT_AVATAR_INDEX_RANGE = (1..32).freeze
  WITHDRAWN_NAME = "탈퇴한 사용자"
  SUSPENSION_REASONS = %w[
    repeated_policy_violations
    spam_or_manipulation
    harassment_or_threats
    privacy_or_deception
    serious_safety_violation
    other
  ].freeze

  def self.suspension_reason_label(reason)
    return reason unless SUSPENSION_REASONS.include?(reason)

    I18n.t("users.suspension_reasons.#{reason}")
  end

  devise :database_authenticatable,
         :registerable,
         :recoverable,
         :rememberable,
         :validatable

  normalizes :email, with: ->(email) { email.strip.downcase }
  normalizes :handle, with: ->(handle) { handle.downcase.presence }

  attr_accessor :handle_required_for_registration, :terms_accepted

  has_one_attached :avatar
  AVATAR_CONTENT_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_AVATAR_SIZE = 5.megabytes

  has_many :bookshelf_entries, dependent: :destroy
  has_many :user_books, dependent: :destroy
  has_many :bookshelves, dependent: :destroy
  has_many :books, through: :bookshelf_entries
  has_many :book_activities, dependent: :destroy
  has_many :jjaeks, dependent: :destroy
  has_many :targeted_jjaeks,
           class_name: "Jjaek",
           foreign_key: :target_user_id,
           inverse_of: :target_user,
           dependent: :nullify
  has_many :comments, dependent: :destroy
  has_many :likes, dependent: :destroy
  has_many :received_notifications,
           class_name: "Notification",
           foreign_key: :recipient_id,
           inverse_of: :recipient,
           dependent: :destroy
  has_many :sent_notifications,
           class_name: "Notification",
           foreign_key: :actor_id,
           inverse_of: :actor,
           dependent: :destroy

  has_many :administered_groups,
           class_name: "Group",
           foreign_key: :group_admin_id,
           inverse_of: :group_admin,
           dependent: :restrict_with_error
  has_many :group_memberships, dependent: :destroy
  has_many :group_list_hidings, dependent: :delete_all
  has_many :group_member_bans, dependent: :destroy
  has_many :group_membership_removals, dependent: :destroy
  has_many :performed_group_membership_removals,
           class_name: "GroupMembershipRemoval",
           foreign_key: :removed_by_id,
           inverse_of: :removed_by,
           dependent: :restrict_with_error
  has_many :group_membership_events, inverse_of: :user
  has_many :performed_group_membership_events,
           class_name: "GroupMembershipEvent",
           foreign_key: :actor_id,
           inverse_of: :actor
  has_many :group_lifecycle_events,
           foreign_key: :actor_id,
           inverse_of: :actor
  has_many :teacher_qualification_changes, inverse_of: :user
  has_many :taught_classrooms, class_name: "Classroom", foreign_key: :teacher_id, inverse_of: :teacher
  has_many :active_group_memberships, -> { active }, class_name: "GroupMembership"
  has_many :joined_groups, through: :active_group_memberships, source: :group

  has_many :active_follows,
           class_name: "Follow",
           foreign_key: :follower_id,
           inverse_of: :follower,
           dependent: :destroy
  has_many :followees, through: :active_follows, source: :followee

  has_many :passive_follows,
           class_name: "Follow",
           foreign_key: :followee_id,
           inverse_of: :followee,
           dependent: :destroy
  has_many :followers, through: :passive_follows, source: :follower

  has_many :requested_book_friendships,
           class_name: "BookFriendship",
           foreign_key: :requester_id,
           inverse_of: :requester,
           dependent: :destroy
  has_many :received_book_friendships,
           class_name: "BookFriendship",
           foreign_key: :addressee_id,
           inverse_of: :addressee,
           dependent: :destroy

  validates :name, presence: true
  validates :handle, presence: true, if: :handle_required_for_registration
  validates :handle, format: { with: HANDLE_FORMAT }, allow_nil: true
  validates :handle, uniqueness: { case_sensitive: false }, allow_nil: true
  validate :handle_is_available
  validate :handle_cannot_change, on: :update
  validate :terms_acceptance_for_registration, if: :handle_required_for_registration
  validates :default_avatar_index,
            inclusion: { in: DEFAULT_AVATAR_INDEX_RANGE },
            allow_nil: true
  validate :avatar_format_and_size
  validates :global_admin, uniqueness: true, if: -> { global_admin? && new_record? }
  validate :global_admin_role_cannot_change, on: :update
  validate :global_admin_account_restrictions, if: :global_admin?

  before_destroy :prevent_global_admin_destruction, prepend: true
  before_validation :assign_default_avatar_index, on: :create
  after_create :create_default_bookshelf!
  after_update :cancel_classroom_transfers_on_admin_revocation, if: -> { saved_change_to_global_admin?(from: true, to: false) }
  after_update_commit :purge_avatar_after_withdrawal, if: -> { saved_change_to_withdrawn_at? && withdrawn? }

  scope :active_accounts, -> { where(withdrawn_at: nil) }

  def self.with_relationship_locks(*users)
    transaction do
      # Use the same order for either direction and reload the accounts under lock.
      users.uniq.sort_by(&:id).each { |user| user.lock!("FOR NO KEY UPDATE") }
      yield
    end
  end

  def withdrawn?
    withdrawn_at.present?
  end

  def to_param
    withdrawn? ? id.to_s : handle_in_database.presence || id.to_s
  end

  def self.find_by_public_param!(param)
    value = param.to_s
    value.match?(/\A[0-9]+\z/) ? find(value) : active_accounts.find_by!(handle: value.downcase)
  end

  def suspended?
    suspended_at.present?
  end

  def active_account?
    !withdrawn?
  end

  def eligible_teacher?
    teacher? && !global_admin? && moderation_status == :active
  end

  def reset_password(new_password, new_password_confirmation)
    if withdrawn?
      errors.add(:reset_password_token, :invalid)
      return false
    end

    super
  end

  def active_for_authentication?
    super && active_account?
  end

  def remember_me?(token, generated_at)
    active_for_authentication? && super
  end

  def inactive_message
    withdrawn? ? :withdrawn : super
  end

  def moderation_status
    return :withdrawn if withdrawn?
    return :suspended if suspended?

    :active
  end

  def current_suspension_action
    ModerationAction.current_suspension_for(self)
  end

  def follows?(other_user)
    followees.exists?(other_user.id)
  end

  def book_friendship_with(other_user)
    BookFriendship.between(self, other_user)
  end

  def book_friend?(other_user)
    book_friendship_with(other_user)&.accepted?
  end

  def default_bookshelf
    bookshelves.find_by(is_default: true)
  end

  def create_default_bookshelf!
    bookshelves.find_or_create_by!(is_default: true) do |bookshelf|
      bookshelf.name = Bookshelf::DEFAULT_NAME
      bookshelf.visibility = :public
    end
  end

  # The caller validated and uploaded this exact blob before acquiring the user lock.
  def save_validated_avatar(blob)
    @validated_avatar_blob = blob
    self.avatar = blob
    save
  ensure
    @validated_avatar_blob = nil
  end

  private

  def global_admin_role_cannot_change
    errors.add(:global_admin, :invalid) if will_save_change_to_global_admin?
  end

  def cancel_classroom_transfers_on_admin_revocation
    Classrooms::TeacherAccountChanges.admin_role_revoked!(self)
  end

  def global_admin_account_restrictions
    errors.add(:teacher, :invalid) if teacher? && will_save_change_to_teacher?
    errors.add(:suspended_at, :invalid) if suspended? && will_save_change_to_suspended_at?
    errors.add(:withdrawn_at, :invalid) if withdrawn? && will_save_change_to_withdrawn_at?
  end

  def prevent_global_admin_destruction
    return unless global_admin_in_database

    errors.add(:global_admin, :invalid)
    throw :abort
  end

  def terms_acceptance_for_registration
    errors.add(:base, I18n.t("legal.registration.consent_required")) unless terms_accepted == "1"
  end

  def avatar_format_and_size
    return unless avatar.attached?

    errors.add(:avatar, :invalid_format) unless AVATAR_CONTENT_TYPES.include?(avatar.blob.content_type)
    errors.add(:avatar, :too_large) if avatar.blob.byte_size > MAX_AVATAR_SIZE
    validate_avatar_image if errors[:avatar].empty? && attachment_changes["avatar"].present?
  end

  def validate_avatar_image
    attachable = attachment_changes.fetch("avatar").attachable
    return if attachable.equal?(@validated_avatar_blob)

    io = case attachable
    when Hash then attachable.fetch(:io)
    when File then attachable
    else attachable.tempfile if attachable.respond_to?(:tempfile)
    end

    if io
      # Hash attachables can contain a StringIO; libvips needs a local file.
      Tempfile.create([ "avatar-validation", ".image" ]) do |file|
        file.binmode
        io.rewind
        IO.copy_stream(io, file)
        file.flush
        process_avatar_image(file)
      end
    else
      avatar.blob.open { |file| process_avatar_image(file) }
    end
  rescue Vips::Error, ImageProcessing::Error, ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError
    errors.add(:avatar, :invalid_format)
  ensure
    io&.rewind
  end

  def process_avatar_image(file)
    result = nil
    ImageProcessingLock.synchronize do
      image = Vips::Image.new_from_file(file.path, access: :sequential, fail_on: :warning)
      unless %w[jpegload pngload webpload].include?(image.get("vips-loader"))
        errors.add(:avatar, :invalid_format)
        return
      end

      # Force decoding and the same resize used by the largest displayed variant.
      result = ImageProcessing::Vips.source(file.path).loader(access: :sequential, fail_on: :warning)
        .resize_to_fill(512, 512).convert("png").call
    end
  ensure
    result&.close!
  end

  def purge_avatar_after_withdrawal
    avatar.purge_later if avatar.attached?
  end

  def handle_is_available
    errors.add(:handle, :reserved) if handle.present? && RESERVED_HANDLES.include?(handle)
  end

  def handle_cannot_change
    return unless will_save_change_to_handle? && handle_in_database.present?

    errors.add(:handle, :immutable)
  end

  def assign_default_avatar_index
    self.default_avatar_index ||= self.class.least_used_default_avatar_index
  end

  def self.least_used_default_avatar_index
    counts = where(default_avatar_index: DEFAULT_AVATAR_INDEX_RANGE)
      .group(:default_avatar_index)
      .count
    minimum_count = DEFAULT_AVATAR_INDEX_RANGE.map { |index| counts.fetch(index, 0) }.min
    DEFAULT_AVATAR_INDEX_RANGE.select { |index| counts.fetch(index, 0) == minimum_count }.sample
  end
end
