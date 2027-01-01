class AddTeacherAssignmentVersionToClassroomConversations < ActiveRecord::Migration[8.1]
  def change
    add_column :classrooms, :teacher_assignment_version, :bigint, default: 1, null: false
    add_check_constraint :classrooms, "teacher_assignment_version > 0", name: "classrooms_positive_teacher_assignment_version"
    add_column :classroom_jjaeks, :teacher_assignment_version, :bigint

    reversible do |direction|
      direction.up do
        # Classroom versions start at 1. Version 0 preserves unmatched conversations as history.
        execute <<~SQL
          UPDATE classroom_jjaeks AS posts
          SET teacher_assignment_version = CASE
            WHEN COALESCE(posts.target_user_id, posts.user_id) = classrooms.teacher_id
              THEN classrooms.teacher_assignment_version
            ELSE 0
          END
          FROM classrooms
          WHERE classrooms.id = posts.classroom_id
            AND (posts.target_user_id IS NOT NULL OR posts.target_student_id IS NOT NULL)
        SQL
      end
    end

    add_check_constraint :classroom_jjaeks, <<~SQL.squish, name: "classroom_jjaeks_valid_teacher_assignment_version"
      (teacher_assignment_version IS NOT NULL) = (target_user_id IS NOT NULL OR target_student_id IS NOT NULL) AND
      (teacher_assignment_version IS NULL OR teacher_assignment_version >= 0)
    SQL
  end
end
