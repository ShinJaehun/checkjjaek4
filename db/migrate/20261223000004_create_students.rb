class CreateStudents < ActiveRecord::Migration[8.1]
  def change
    create_table :students do |t|
      t.references :classroom, null: false, foreign_key: true
      t.string :name, null: false
      t.integer :student_number, null: false
      t.string :avatar_key, null: false
      t.boolean :active, default: true, null: false
      t.timestamps
    end

    add_index :students, [ :classroom_id, :student_number ], unique: true,
              where: "active", name: "index_students_on_active_classroom_number"
    add_check_constraint :students, "student_number > 0", name: "students_positive_number"
  end
end
