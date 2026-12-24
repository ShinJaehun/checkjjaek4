module ClassroomContentActor
  extend ActiveSupport::Concern

  included do
    belongs_to :student, optional: true
    belongs_to :user, optional: true

    attr_readonly :student_id, :user_id
    validate :actor_belongs_to_classroom, on: :create
  end

  def author
    student || user
  end

  def authored_by?(actor)
    case actor
    when Student then student_id == actor.id
    when User then user_id == actor.id
    else false
    end
  end

  private

  def actor_belongs_to_classroom
    if (student_id.present? || student.present?) == (user_id.present? || user.present?)
      errors.add(:base, :invalid)
    elsif student_id.present? || student.present?
      errors.add(:student, :invalid) unless student&.active? && student.classroom == classroom
    else
      errors.add(:user, :invalid) unless user&.teacher? && user.moderation_status == :active && user.id == classroom&.teacher_id
    end
  end
end
