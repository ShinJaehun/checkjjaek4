class CreateClassroomFeed < ActiveRecord::Migration[8.1]
  def change
    create_table :classroom_jjaeks do |t|
      t.references :classroom, null: false, foreign_key: true, index: false
      t.references :student, foreign_key: true
      t.references :user, foreign_key: true
      t.text :content
      t.datetime :deleted_at
      t.datetime :content_edited_at
      t.integer :edit_version, default: 0, null: false
      t.timestamps

      t.index [ :classroom_id, :created_at, :id ]
      t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_jjaeks_one_actor"
      t.check_constraint "(content IS NULL) = (deleted_at IS NOT NULL)", name: "classroom_jjaeks_tombstone_content"
    end

    create_table :classroom_comments do |t|
      t.references :classroom_jjaek, null: false, foreign_key: true
      t.references :student, foreign_key: true
      t.references :user, foreign_key: true
      t.text :content, null: false
      t.integer :edit_version, default: 0, null: false
      t.timestamps

      t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_comments_one_actor"
    end

    create_table :classroom_likes do |t|
      t.references :classroom_jjaek, null: false, foreign_key: true
      t.references :student, foreign_key: true
      t.references :user, foreign_key: true
      t.timestamps

      t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_likes_one_actor"
      t.index [ :classroom_jjaek_id, :student_id ], unique: true, where: "student_id IS NOT NULL",
              name: "index_classroom_likes_on_jjaek_and_student"
      t.index [ :classroom_jjaek_id, :user_id ], unique: true, where: "user_id IS NOT NULL",
              name: "index_classroom_likes_on_jjaek_and_user"
    end

    create_table :classroom_jjaek_books do |t|
      t.references :classroom_jjaek, null: false, foreign_key: true, index: false
      t.references :book, null: false, foreign_key: true
      t.integer :position, null: false
      t.timestamps

      t.index [ :classroom_jjaek_id, :book_id ], unique: true, name: "index_classroom_jjaek_books_on_jjaek_and_book"
      t.index [ :classroom_jjaek_id, :position ], unique: true, name: "index_classroom_jjaek_books_on_jjaek_and_position"
      t.check_constraint "position BETWEEN 0 AND 4", name: "classroom_jjaek_books_position_range"
    end

    create_table :classroom_jjaek_tags do |t|
      t.references :classroom_jjaek, null: false, foreign_key: true, index: false
      t.string :name, null: false, limit: 199
      t.timestamps

      t.index [ :classroom_jjaek_id, :name ], unique: true
      t.index [ :name, :classroom_jjaek_id ]
    end
  end
end
