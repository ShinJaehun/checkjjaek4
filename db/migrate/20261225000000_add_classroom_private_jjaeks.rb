class AddClassroomPrivateJjaeks < ActiveRecord::Migration[8.1]
  def change
    add_reference :classroom_jjaeks, :target_user, foreign_key: { to_table: :users }
    add_reference :classroom_jjaeks, :target_student, foreign_key: { to_table: :students }
    add_check_constraint :classroom_jjaeks, <<~SQL.squish, name: "classroom_jjaeks_valid_target"
      (target_user_id IS NULL OR student_id IS NOT NULL) AND
      (target_student_id IS NULL OR user_id IS NOT NULL) AND
      (target_user_id IS NULL OR target_student_id IS NULL)
    SQL
  end
end
