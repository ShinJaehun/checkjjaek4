class Classroom < ApplicationRecord
  BRAND_COLORS = Group::BRAND_COLORS
  MAX_CLASSROOMS = 3
  MAX_ACTIVE_STUDENTS = 40
  REASON_LIMIT = 500

  enum :lifecycle_status,
       { pending_approval: 0, active: 1, inactive: 2, rejected: 3, cancelled: 4 },
       default: :pending_approval,
       validate: true

  belongs_to :teacher, class_name: "User", inverse_of: :taught_classrooms
  has_many :lifecycle_events, class_name: "ClassroomLifecycleEvent", inverse_of: :classroom
  has_many :transfer_requests, class_name: "ClassroomTransferRequest", inverse_of: :classroom
  has_many :students, inverse_of: :classroom
  has_many :classroom_jjaeks, inverse_of: :classroom
  has_many :student_login_attempts
  encrypts :student_login_token, deterministic: true

  before_validation :assign_student_login_token, if: :student_login_token_required?
  before_update :invalidate_student_authentication, if: :student_access_ending?

  scope :counted_towards_limit, -> { where(lifecycle_status: %i[pending_approval active]) }

  validates :name, presence: true
  validates :description, length: { maximum: REASON_LIMIT }, if: :will_save_change_to_description?
  validates :brand_color, inclusion: { in: BRAND_COLORS.keys }
  validates :approved_at, presence: true, if: -> { active? || inactive? }
  validates :closed_at, :closure_reason, presence: true, if: :inactive?
  validates :closure_reason, :operation_suspension_reason, length: { maximum: REASON_LIMIT }, allow_nil: true
  validates :operation_suspension_reason, presence: true, if: -> { operation_suspended_at.present? }
  validates :operation_suspended_at, presence: true, if: -> { operation_suspension_reason.present? }
  validate :lifecycle_status_transition_must_be_valid, on: :update
  validate :teacher_must_be_a_member_account, if: :will_save_change_to_teacher_id?
  validate :teacher_cannot_change, on: :update

  def operation_suspended?
    active? && operation_suspended_at.present?
  end

  def student_login_available?
    active? && !operation_suspended? && student_login_token.present?
  end

  def current_status
    operation_suspended? ? :suspended : lifecycle_status.to_sym
  end

  def brand_color_hex
    BRAND_COLORS.fetch(brand_color)
  end

  def active_students_count
    students.active.count
  end

  def remaining_student_capacity
    [ MAX_ACTIVE_STUDENTS - active_students_count, 0 ].max
  end

  def next_student_number
    students.active.maximum(:student_number).to_i + 1
  end

  def current_suspension_event
    return unless operation_suspended?

    event = lifecycle_events.where(event_type: %i[operation_suspended operation_restored]).order(:id).last
    event if event&.operation_suspended? && event.created_at >= operation_suspended_at
  end

  def latest_lifecycle_change_id
    lifecycle_events.operation_history.where.not(event_type: :teacher_transfer_requested).maximum(:id)
  end

  def record_event!(event_type:, actor:, detail: nil, cause: nil)
    event = lifecycle_events.create!(teacher_id:, actor:, event_type:, detail:, cause:)
    Notifications::ClassroomLifecycleNotifier.schedule(event:)
    event
  end

  def transition!(attributes, event_type:, actor:, detail: nil, cause: nil)
    transaction(requires_new: true) do
      update!(attributes)
      event = record_event!(event_type:, actor:, detail:, cause:)
      cancel_transfer_requests!(event)
      event
    end
  end

  def suspend_operation!(actor:, reason:, cause: nil)
    transition!(
      { operation_suspended_at: Time.current, operation_suspension_reason: reason },
      event_type: :operation_suspended, actor:, detail: reason, cause:
    )
  end

  def restore_operation!(actor:, reason: nil, cause: nil)
    transition!(
      { operation_suspended_at: nil, operation_suspension_reason: nil, operation_restoration_requested_at: nil },
      event_type: :operation_restored, actor:, detail: reason, cause:
    )
  end

  # The caller holds the classroom lock and has authorized the request for this suspension.
  def request_operation_restoration!(actor:, suspension:)
    return if operation_restoration_requested_at?

    now = Time.current
    update!(operation_restoration_requested_at: now)
    return if lifecycle_events.operation_restoration_requested.exists?(suspension_event: suspension)

    event = lifecycle_events.operation_restoration_requested.create!(
      teacher_id:, actor:, suspension_event: suspension, classroom_name: name, created_at: now
    )
    Notifications::ClassroomLifecycleNotifier.schedule(event:)
  end

  def close_operation!(actor:, reason:, cause: nil)
    transition!(
      { lifecycle_status: :inactive, closed_at: Time.current, closure_reason: reason, operation_restoration_requested_at: nil },
      event_type: actor ? :operations_closed : :automatically_closed, actor:, detail: reason, cause:
    )
  end

  private

  def cancel_transfer_requests!(event)
    case event.event_type
    when "operations_closed", "automatically_closed"
      transfer_requests.cancel_pending!(reason: "classroom_closed", actor: event.actor)
    when "operation_suspended"
      transfer_requests.authority_classroom.cancel_pending!(reason: "classroom_suspended", actor: event.actor)
    when "operation_restored"
      transfer_requests.authority_platform.cancel_pending!(reason: "classroom_restored", actor: event.actor)
    end
  end

  def student_login_token_required?
    active? && student_login_token.blank?
  end

  def assign_student_login_token
    self.student_login_token = SecureRandom.urlsafe_base64(32)
  end

  def student_access_ending?
    (will_save_change_to_lifecycle_status? && inactive?) ||
      (will_save_change_to_operation_suspended_at? && operation_suspended_at.present?)
  end

  def invalidate_student_authentication
    self.session_version += 1
  end

  def teacher_cannot_change
    errors.add(:teacher_id, :invalid) if will_save_change_to_teacher_id?
  end

  def teacher_must_be_a_member_account
    errors.add(:teacher, :invalid) if teacher&.global_admin?
  end

  def lifecycle_status_transition_must_be_valid
    return unless will_save_change_to_lifecycle_status?
    return if lifecycle_status_change_to_be_saved.in?([
      %w[pending_approval active], %w[pending_approval rejected],
      %w[pending_approval cancelled], %w[active inactive]
    ])

    errors.add(:lifecycle_status, :invalid)
  end
end
