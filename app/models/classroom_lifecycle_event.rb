class ClassroomLifecycleEvent < ApplicationRecord
  enum :event_type, {
    opening_requested: 0,
    opening_approved: 1,
    opening_rejected: 2,
    opening_cancelled: 3,
    operation_suspended: 4,
    operation_restored: 5,
    operations_closed: 6,
    automatically_closed: 7
  }, validate: true

  belongs_to :classroom, inverse_of: :lifecycle_events
  belongs_to :teacher, class_name: "User"
  belongs_to :actor, class_name: "User", optional: true

  validates :actor, presence: true, unless: :automatically_closed?
  validates :actor, absence: true, if: :automatically_closed?
  validates :detail, length: { maximum: Classroom::REASON_LIMIT }, allow_nil: true
  validates :detail, presence: true, if: -> {
    opening_requested? || opening_rejected? || operation_suspended? || operation_restored? ||
      operations_closed? || automatically_closed?
  }
  validates :cause, inclusion: {
    in: %w[teacher_registration_revoked account_suspended account_withdrawn annual_closure]
  }, allow_nil: true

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
