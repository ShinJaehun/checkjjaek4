class ClassroomAnnualClosureJob < ApplicationJob
  def perform
    now = Time.current.in_time_zone("Asia/Seoul")
    boundary = now.change(month: 3, day: 1, hour: 0, min: 0, sec: 0)
    boundary = boundary.prev_year if now < boundary

    Classroom.active.where(approved_at: ...boundary).find_each do |classroom|
      loop do
        break unless close_if_due(classroom, boundary) == :assignment_changed
      end
    end
  end

  private

  def close_if_due(classroom, boundary)
    teacher = classroom.teacher
    assignment_version = classroom.teacher_assignment_version
    teacher.with_lock("FOR NO KEY UPDATE") do
      classroom.with_lock do
        next unless classroom.active? && classroom.approved_at < boundary
        next :assignment_changed if classroom.teacher_id != teacher.id || classroom.teacher_assignment_version != assignment_version

        classroom.close_operation!(actor: nil, reason: "annual_closure", cause: "annual_closure")
      end
    end
  end
end
