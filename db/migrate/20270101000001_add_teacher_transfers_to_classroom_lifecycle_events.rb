class AddTeacherTransfersToClassroomLifecycleEvents < ActiveRecord::Migration[8.1]
  def change
    add_reference :classroom_lifecycle_events, :previous_teacher, foreign_key: { to_table: :users }
    add_column :classroom_lifecycle_events, :previous_teacher_assignment_version, :bigint
    add_column :classroom_lifecycle_events, :teacher_assignment_version, :bigint
    add_column :classroom_lifecycle_events, :transfer_authority, :string

    remove_check_constraint :classroom_lifecycle_events,
      "(event_type IN (0, 1, 2, 3, 4, 5, 6) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
      name: "classroom_lifecycle_events_valid_actor"
    add_check_constraint :classroom_lifecycle_events,
      "(event_type IN (0, 1, 2, 3, 4, 5, 6, 8) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
      name: "classroom_lifecycle_events_valid_actor"

    add_check_constraint :classroom_lifecycle_events, <<~SQL.squish, name: "classroom_lifecycle_events_valid_transfer"
      CASE WHEN event_type = 8 THEN
        previous_teacher_id IS NOT NULL AND previous_teacher_id != teacher_id AND
        previous_teacher_assignment_version IS NOT NULL AND previous_teacher_assignment_version > 0 AND
        teacher_assignment_version IS NOT NULL AND teacher_assignment_version = previous_teacher_assignment_version + 1 AND
        transfer_authority IS NOT NULL AND
        (transfer_authority = 'platform' OR (transfer_authority = 'classroom' AND actor_id = previous_teacher_id))
      ELSE
        previous_teacher_id IS NULL AND previous_teacher_assignment_version IS NULL AND
        teacher_assignment_version IS NULL AND transfer_authority IS NULL
      END
    SQL
  end
end
