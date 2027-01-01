class CreateClassroomTransferRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :classroom_transfer_requests do |t|
      t.references :classroom, null: false, foreign_key: true
      t.references :requester, null: false, foreign_key: { to_table: :users }
      t.references :previous_teacher, null: false, foreign_key: { to_table: :users }
      t.references :target_teacher, null: false, foreign_key: { to_table: :users }
      t.bigint :teacher_assignment_version, null: false
      t.string :authority, null: false
      t.integer :status, null: false, default: 0
      t.references :processed_by, foreign_key: { to_table: :users }
      t.datetime :processed_at
      t.string :cancellation_reason
      t.timestamps
    end

    add_index :classroom_transfer_requests, :classroom_id, where: "status = 0", unique: true,
      name: "index_classroom_transfer_requests_on_pending_classroom"
    add_check_constraint :classroom_transfer_requests, <<~SQL.squish, name: "classroom_transfer_requests_valid_assignment"
      teacher_assignment_version > 0 AND target_teacher_id <> requester_id AND target_teacher_id <> previous_teacher_id AND
      (authority = 'platform' OR (authority = 'classroom' AND requester_id = previous_teacher_id))
    SQL
    add_check_constraint :classroom_transfer_requests, <<~SQL.squish, name: "classroom_transfer_requests_valid_processing"
      (status = 0 AND processed_at IS NULL AND processed_by_id IS NULL AND cancellation_reason IS NULL) OR
      (status IN (1, 2) AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND
        processed_by_id = target_teacher_id AND cancellation_reason IS NULL) OR
      (status = 3 AND processed_at IS NOT NULL AND
        (cancellation_reason IS NOT NULL OR (processed_by_id IS NOT NULL AND processed_by_id = requester_id)))
    SQL

    add_reference :classroom_lifecycle_events, :transfer_request, index: { unique: true }, foreign_key: { to_table: :classroom_transfer_requests }
    add_check_constraint :classroom_lifecycle_events, "transfer_request_id IS NULL OR event_type = 8",
      name: "classroom_lifecycle_events_transfer_request_type"
  end
end
