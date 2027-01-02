class ClassroomLifecycleEvent < ApplicationRecord
  enum :event_type, {
    opening_requested: 0,
    opening_approved: 1,
    opening_rejected: 2,
    opening_cancelled: 3,
    operation_suspended: 4,
    operation_restored: 5,
    operations_closed: 6,
    automatically_closed: 7,
    teacher_transferred: 8,
    teacher_transfer_requested: 9,
    teacher_transfer_rejected: 10,
    teacher_transfer_cancelled: 11,
    teacher_transfer_auto_cancelled: 12,
    operation_restoration_requested: 13
  }, validate: true

  belongs_to :classroom, inverse_of: :lifecycle_events
  belongs_to :teacher, class_name: "User"
  belongs_to :previous_teacher, class_name: "User", optional: true
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :transfer_request, class_name: "ClassroomTransferRequest", optional: true
  belongs_to :suspension_event, class_name: "ClassroomLifecycleEvent", optional: true

  scope :operation_history, -> {
    where.not(event_type: %i[teacher_transfer_rejected teacher_transfer_cancelled teacher_transfer_auto_cancelled operation_restoration_requested])
  }

  validates :actor, presence: true, unless: -> { automatically_closed? || teacher_transfer_auto_cancelled? }
  validates :actor, absence: true, if: :automatically_closed?
  validates :detail, length: { maximum: Classroom::REASON_LIMIT }, allow_nil: true
  validates :detail, presence: true, if: -> {
    opening_rejected? || operation_suspended? || (operation_restored? && cause != "transfer_accepted") ||
      operations_closed? || automatically_closed?
  }
  validates :cause, inclusion: {
    in: %w[teacher_registration_revoked account_suspended account_withdrawn annual_closure transfer_accepted]
  }, allow_nil: true
  validates :previous_teacher, :previous_teacher_assignment_version, :teacher_assignment_version,
            presence: true, if: :teacher_transferred?
  validates :transfer_authority, inclusion: { in: %w[classroom platform] }, if: :teacher_transferred?
  validates :transfer_request, presence: true, if: -> {
    teacher_transfer_requested? || teacher_transfer_rejected? || teacher_transfer_cancelled? || teacher_transfer_auto_cancelled?
  }
  validates :suspension_event, presence: true, if: :operation_restoration_requested?

  def detail_label
    cause.present? ? I18n.t("classrooms.causes.#{cause}") : detail
  end

  def readonly?
    persisted? || super
  end

  def delete
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is append-only" if persisted?

    super
  end
end
