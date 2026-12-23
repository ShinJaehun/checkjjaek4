class StudentLoginAttempt < ApplicationRecord
  belongs_to :classroom
  belongs_to :student, optional: true

  scope :currently_blocked, -> { where(blocked: true).where("expires_at > ?", Time.current) }
end
