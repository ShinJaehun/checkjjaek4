class TeacherQualificationChange < ApplicationRecord
  enum :action, { grant: 0, revoke: 1 }, validate: true

  belongs_to :user, inverse_of: :teacher_qualification_changes
  belongs_to :actor, class_name: "User"

  def readonly?
    persisted? || super
  end

  def delete
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is append-only" if persisted?

    super
  end
end
