class AddClassroomStudentAuthentication < ActiveRecord::Migration[8.1]
  class MigrationStudent < ActiveRecord::Base
    self.table_name = "students"
    encrypts :student_pin
  end

  class MigrationClassroom < ActiveRecord::Base
    self.table_name = "classrooms"
    encrypts :student_login_token, deterministic: true
  end

  def up
    add_column :students, :student_pin, :text
    add_column :students, :session_version, :bigint, default: 0, null: false
    add_column :classrooms, :student_login_token, :text
    add_column :classrooms, :session_version, :bigint, default: 0, null: false
    add_index :classrooms, :student_login_token, unique: true

    MigrationStudent.reset_column_information
    MigrationClassroom.reset_column_information
    MigrationStudent.find_each do |student|
      student.update_columns(student_pin: format("%04d", SecureRandom.random_number(10_000)))
    end
    MigrationClassroom.where(lifecycle_status: 1).find_each do |classroom|
      classroom.update_columns(student_login_token: SecureRandom.urlsafe_base64(32))
    end
    change_column_null :students, :student_pin, false

    create_table :student_login_attempts do |t|
      t.references :classroom, null: false, foreign_key: true
      t.references :student, foreign_key: true
      t.string :scope_key, null: false
      t.integer :failure_count, null: false, default: 0
      t.boolean :blocked, null: false, default: false
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :student_login_attempts, [ :classroom_id, :scope_key ], unique: true

    create_table :student_management_events do |t|
      t.references :classroom, null: false, foreign_key: true
      t.references :student, foreign_key: true
      t.references :actor, foreign_key: { to_table: :users }
      t.references :actor_student, foreign_key: { to_table: :students }
      t.string :event_type, null: false
      t.bigint :student_ids, array: true, default: [], null: false
      t.datetime :created_at, null: false
    end
    add_check_constraint :student_management_events,
                         "(actor_id IS NULL) <> (actor_student_id IS NULL)",
                         name: "student_management_event_requires_one_actor"
  end

  def down
    drop_table :student_management_events
    drop_table :student_login_attempts
    remove_index :classrooms, :student_login_token
    remove_column :classrooms, :student_login_token
    remove_column :classrooms, :session_version
    remove_column :students, :student_pin
    remove_column :students, :session_version
  end
end
