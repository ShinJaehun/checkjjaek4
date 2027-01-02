class AddClassroomTransferNotifications < ActiveRecord::Migration[8.1]
  def change
    add_column :classroom_lifecycle_events, :classroom_name, :string
    add_reference :classroom_lifecycle_events, :suspension_event, index: { unique: true },
                  foreign_key: { to_table: :classroom_lifecycle_events }
    add_check_constraint :classroom_lifecycle_events, "(event_type = 13) = (suspension_event_id IS NOT NULL)",
                         name: "classroom_lifecycle_events_restoration_request_suspension"

    remove_check_constraint :classroom_lifecycle_events,
      "(event_type IN (0, 1, 2, 3, 4, 5, 6, 8, 9) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
      name: "classroom_lifecycle_events_valid_actor"
    add_check_constraint :classroom_lifecycle_events, <<~SQL.squish, name: "classroom_lifecycle_events_valid_actor"
      (event_type IN (0, 1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 13) AND actor_id IS NOT NULL) OR
      (event_type = 7 AND actor_id IS NULL) OR event_type = 12
    SQL

    remove_check_constraint :classroom_lifecycle_events, <<~SQL.squish, name: "classroom_lifecycle_events_transfer_request_type"
      (transfer_request_id IS NULL OR event_type IN (8, 9)) AND
      (event_type <> 9 OR transfer_request_id IS NOT NULL)
    SQL
    add_check_constraint :classroom_lifecycle_events, <<~SQL.squish, name: "classroom_lifecycle_events_transfer_request_type"
      (transfer_request_id IS NULL OR event_type IN (8, 9, 10, 11, 12)) AND
      (event_type NOT IN (9, 10, 11, 12) OR transfer_request_id IS NOT NULL)
    SQL

    remove_check_constraint :notifications, <<~SQL.squish, name: "notifications_valid_actor"
      CASE WHEN notifiable_type = 'ClassroomLifecycleEvent' AND action = 45
        THEN actor_id IS NULL AND actor_student_id IS NULL
        ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)
      END
    SQL
    add_check_constraint :notifications, <<~SQL.squish, name: "notifications_valid_actor"
      CASE WHEN notifiable_type = 'ClassroomLifecycleEvent' AND action IN (45, 56)
        THEN actor_id IS NULL AND actor_student_id IS NULL
        ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)
      END
    SQL
    add_index :notifications, [ :notifiable_id, :recipient_id ], unique: true,
              where: "notifiable_type = 'ClassroomLifecycleEvent' AND action = 56",
              name: "index_notifications_on_classroom_transfer_auto_cancel_recipient"
  end
end
