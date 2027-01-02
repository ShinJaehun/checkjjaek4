class GroupAdminTransferEvent < ApplicationRecord
  enum :event_type, { requested: 0, accepted: 1, rejected: 2, cancelled: 3, automatically_cancelled: 4 }, validate: true
  enum :authority, { group_admin: "group_admin", member: "member", platform: "platform" }, validate: true

  belongs_to :admin_transfer_request, class_name: "GroupAdminTransferRequest", inverse_of: :events
  belongs_to :actor, class_name: "User"

  def readonly?
    persisted? || super
  end

  def delete
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is append-only" if persisted?

    super
  end
end
