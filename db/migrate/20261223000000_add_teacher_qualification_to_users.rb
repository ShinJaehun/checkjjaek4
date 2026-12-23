class AddTeacherQualificationToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :teacher, :boolean, default: false, null: false

    create_table :teacher_qualification_changes do |t|
      t.references :user, null: false, foreign_key: true
      t.references :actor, null: false, foreign_key: { to_table: :users }
      t.integer :action, null: false
      t.text :reason, null: false
      t.datetime :created_at, null: false
    end

    add_check_constraint :teacher_qualification_changes, "action IN (0, 1)",
                         name: "teacher_qualification_changes_valid_action"
  end
end
