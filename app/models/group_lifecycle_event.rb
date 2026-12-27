class GroupLifecycleEvent < ApplicationRecord
  LEGACY_EVENT_TYPES = %w[operations_reactivated operations_closed_by_admin].freeze

  enum :event_type,
       {
         opening_requested: 0,
         opening_approved: 1,
         operations_closed: 2,
         reactivation_requested: 3,
         reactivation_approved: 4,
         opening_rejected: 5,
         opening_cancelled: 6,
         reactivation_rejected: 7,
         reactivation_withdrawn: 8,
         operations_reactivated: 9,
         operations_closed_by_admin: 10
       },
       validate: true

  belongs_to :group
  belongs_to :actor, class_name: "User", inverse_of: :group_lifecycle_events

  validates :detail, length: { maximum: 500 }, allow_nil: true
  validates :detail, presence: true, if: -> { opening_rejected? || reactivation_rejected? }
  validates :event_type, exclusion: { in: LEGACY_EVENT_TYPES }, on: :create
  validate :only_pending_opening_detail_can_change, on: :update

  private

  def only_pending_opening_detail_can_change
    allowed = opening_requested? && group.pending_approval? && group.closed_at.nil? &&
      will_save_change_to_detail? && (changes_to_save.keys - [ "detail" ]).empty?
    errors.add(:base, :invalid) unless allowed
  end
end
