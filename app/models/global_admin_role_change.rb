class GlobalAdminRoleChange < ApplicationRecord
  enum :action, { grant: 0, revoke: 1 }

  belongs_to :user

  def readonly?
    true
  end

  def delete
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is read only"
  end
end
