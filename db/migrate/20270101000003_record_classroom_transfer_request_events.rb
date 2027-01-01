class RecordClassroomTransferRequestEvents < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :classroom_lifecycle_events,
      "(event_type IN (0, 1, 2, 3, 4, 5, 6, 8) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
      name: "classroom_lifecycle_events_valid_actor"
    add_check_constraint :classroom_lifecycle_events,
      "(event_type IN (0, 1, 2, 3, 4, 5, 6, 8, 9) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
      name: "classroom_lifecycle_events_valid_actor"

    remove_check_constraint :classroom_lifecycle_events, "transfer_request_id IS NULL OR event_type = 8",
      name: "classroom_lifecycle_events_transfer_request_type"
    add_check_constraint :classroom_lifecycle_events, <<~SQL.squish, name: "classroom_lifecycle_events_transfer_request_type"
      (transfer_request_id IS NULL OR event_type IN (8, 9)) AND
      (event_type <> 9 OR transfer_request_id IS NOT NULL)
    SQL

    remove_index :classroom_lifecycle_events, :transfer_request_id, unique: true
    add_index :classroom_lifecycle_events, [ :transfer_request_id, :event_type ], unique: true,
      name: "index_classroom_lifecycle_events_on_request_and_type"

    reversible do |direction|
      direction.up do
        execute <<~SQL
          INSERT INTO classroom_lifecycle_events (classroom_id, teacher_id, actor_id, transfer_request_id, event_type, created_at)
          SELECT classroom_id, previous_teacher_id, requester_id, id, 9, created_at
          FROM classroom_transfer_requests
          ON CONFLICT (transfer_request_id, event_type) DO NOTHING
        SQL
      end
    end
  end
end
