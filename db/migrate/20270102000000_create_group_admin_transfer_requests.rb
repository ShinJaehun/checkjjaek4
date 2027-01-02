class CreateGroupAdminTransferRequests < ActiveRecord::Migration[8.1]
  def change
    add_column :groups, :admin_transfer_version, :bigint, default: 0, null: false
    add_check_constraint :groups, "admin_transfer_version >= 0", name: "groups_valid_admin_transfer_version"

    create_table :group_admin_transfer_requests do |t|
      t.references :group, null: false, foreign_key: true
      t.references :requester, null: false, foreign_key: { to_table: :users }
      t.references :target, null: false, foreign_key: { to_table: :users }
      t.bigint :admin_transfer_version, null: false
      t.integer :status, default: 0, null: false
      t.references :processed_by, foreign_key: { to_table: :users }
      t.datetime :processed_at
      t.string :cancellation_reason
      t.timestamps
    end

    add_index :group_admin_transfer_requests, :group_id, unique: true, where: "status = 0",
      name: "index_group_admin_transfer_requests_on_pending_group"
    add_check_constraint :group_admin_transfer_requests,
      "admin_transfer_version >= 0 AND requester_id <> target_id",
      name: "group_admin_transfer_requests_valid_assignment"
    add_check_constraint :group_admin_transfer_requests, <<~SQL.squish, name: "group_admin_transfer_requests_valid_processing"
      (status = 0 AND processed_at IS NULL AND processed_by_id IS NULL AND cancellation_reason IS NULL) OR
      (status IN (1, 2) AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND
        processed_by_id = target_id AND cancellation_reason IS NULL) OR
      (status = 3 AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND
        (cancellation_reason IS NOT NULL OR processed_by_id = requester_id))
    SQL

    create_table :group_admin_transfer_events do |t|
      t.references :admin_transfer_request, null: false, index: false,
        foreign_key: { to_table: :group_admin_transfer_requests, on_delete: :cascade }
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.integer :event_type, null: false
      t.string :authority, null: false
      t.datetime :created_at, null: false
    end
    add_index :group_admin_transfer_events, [ :admin_transfer_request_id, :event_type ], unique: true,
      name: "index_group_admin_transfer_events_on_request_and_type"
    add_index :group_admin_transfer_events, :admin_transfer_request_id, unique: true, where: "event_type <> 0",
      name: "index_group_admin_transfer_events_on_final_event"
    add_check_constraint :group_admin_transfer_events, "event_type IN (0, 1, 2, 3, 4)",
      name: "group_admin_transfer_events_valid_type"
    add_check_constraint :group_admin_transfer_events, "authority IN ('group_admin', 'member', 'platform')",
      name: "group_admin_transfer_events_valid_authority"

    add_reference :group_membership_events, :admin_transfer_request,
      foreign_key: { to_table: :group_admin_transfer_requests }
  end
end
