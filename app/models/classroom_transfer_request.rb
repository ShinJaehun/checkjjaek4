class ClassroomTransferRequest < ApplicationRecord
  enum :status, { pending: 0, accepted: 1, rejected: 2, cancelled: 3 }, validate: true
  enum :authority, { classroom: "classroom", platform: "platform" }, prefix: true, validate: true

  belongs_to :classroom, inverse_of: :transfer_requests
  belongs_to :requester, class_name: "User"
  belongs_to :previous_teacher, class_name: "User"
  belongs_to :target_teacher, class_name: "User"
  belongs_to :processed_by, class_name: "User", optional: true

  attr_readonly :classroom_id, :requester_id, :previous_teacher_id, :target_teacher_id, :teacher_assignment_version, :authority,
                :restore_on_acceptance
  validates :teacher_assignment_version, numericality: { only_integer: true, greater_than: 0 }
  validate :must_start_pending, on: :create
  validate :must_be_pending_to_process, on: :update
  before_destroy :preserve_request_history

  # The caller holds the affected classroom locks within the condition-change transaction.
  def self.cancel_pending!(reason:, actor: nil)
    now = Time.current
    pending.find_each do |request|
      request.update!(status: :cancelled, processed_by: actor, processed_at: now, cancellation_reason: reason)
      request.record_event!(:teacher_transfer_auto_cancelled, actor:, created_at: now)
    end
  end

  def record_event!(event_type, actor:, teacher: previous_teacher, **attributes)
    event = classroom.lifecycle_events.create!(
      event_type:, actor:, teacher:, transfer_request: self, classroom_name: classroom.name, **attributes
    )
    Notifications::ClassroomLifecycleNotifier.schedule(event:)
    event
  end

  private

  def must_start_pending
    errors.add(:status, :invalid) unless pending?
  end

  def must_be_pending_to_process
    errors.add(:status, :invalid) unless status_in_database == "pending" && !pending?
  end

  def preserve_request_history
    throw :abort
  end
end
