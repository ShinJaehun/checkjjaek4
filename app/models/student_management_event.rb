class StudentManagementEvent < ApplicationRecord
  belongs_to :classroom
  belongs_to :student, optional: true
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :actor_student, class_name: "Student", optional: true

  def self.record!(classroom:, actor:, event_type:, student: nil, student_ids: [])
    create!(classroom:, student:, event_type:, student_ids:,
            actor: actor.is_a?(User) ? actor : nil,
            actor_student: actor.is_a?(Student) ? actor : nil)
  end

  def readonly?
    persisted? || super
  end

  def delete
    raise ActiveRecord::ReadOnlyRecord, "#{self.class.name} is append-only" if persisted?

    super
  end
end
