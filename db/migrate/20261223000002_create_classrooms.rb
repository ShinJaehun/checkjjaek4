class CreateClassrooms < ActiveRecord::Migration[8.1]
  def change
    create_table :classrooms do |t|
      t.references :teacher, null: false, foreign_key: { to_table: :users }
      t.string :name, null: false
      t.text :description
      t.text :application_purpose, null: false
      t.string :brand_color, default: "stone", null: false
      t.integer :lifecycle_status, default: 0, null: false
      t.datetime :approved_at
      t.datetime :operation_suspended_at
      t.text :operation_suspension_reason
      t.datetime :closed_at
      t.text :closure_reason
      t.timestamps
    end

    add_index :classrooms, [ :teacher_id, :lifecycle_status ]
    add_index :classrooms, [ :lifecycle_status, :approved_at ]
    add_check_constraint :classrooms, "lifecycle_status IN (0, 1, 2, 3, 4)", name: "classrooms_valid_lifecycle_status"
    add_check_constraint :classrooms, "brand_color IN ('stone', 'red', 'orange', 'amber', 'emerald', 'teal', 'blue', 'violet')",
                         name: "classrooms_valid_brand_color"

    create_table :classroom_lifecycle_events do |t|
      t.references :classroom, null: false, foreign_key: true
      t.references :teacher, null: false, foreign_key: { to_table: :users }
      t.references :actor, foreign_key: { to_table: :users }
      t.integer :event_type, null: false
      t.text :detail
      t.string :cause
      t.datetime :created_at, null: false
    end

    add_check_constraint :classroom_lifecycle_events,
                         "(event_type IN (0, 1, 2, 3, 4, 5, 6) AND actor_id IS NOT NULL) OR (event_type = 7 AND actor_id IS NULL)",
                         name: "classroom_lifecycle_events_valid_actor"
  end
end
