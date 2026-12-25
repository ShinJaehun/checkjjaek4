class CreateStudentLibraries < ActiveRecord::Migration[8.1]
  def up
    create_student_bookshelves
    create_student_books
    create_student_bookshelf_entries
    create_student_book_stickers
    create_student_book_activities

    execute <<~SQL
      INSERT INTO student_bookshelves (student_id, name, is_default, color_key, position, created_at, updated_at)
      SELECT id, '내 책장', TRUE, 'stone', 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM students
      ON CONFLICT (student_id) WHERE is_default DO NOTHING
    SQL
  end

  def down
    drop_table :student_book_activities
    drop_table :student_book_stickers
    drop_table :student_bookshelf_entries
    drop_table :student_books
    drop_table :student_bookshelves
  end

  private

  def create_student_bookshelves
    create_table :student_bookshelves do |t|
      t.references :student, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :name, null: false
      t.boolean :is_default, default: false, null: false
      t.string :color_key, default: "stone", null: false
      t.integer :position, null: false
      t.timestamps

      t.index %i[student_id name], unique: true
      t.index :student_id, unique: true, where: "is_default", name: "index_student_bookshelves_on_default_student"
      t.index %i[id student_id], unique: true
      t.check_constraint "color_key IN ('stone', 'red', 'orange', 'yellow', 'green', 'blue', 'purple', 'pink')",
                         name: "student_bookshelves_valid_color"
      t.check_constraint <<~SQL.squish, name: "student_bookshelves_default_and_position"
        (is_default AND position = 0 AND name = '내 책장' AND color_key = 'stone') OR
        (NOT is_default AND position > 0 AND name <> '내 책장')
      SQL
    end
  end

  def create_student_books
    create_table :student_books do |t|
      t.references :student, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :book, null: false, foreign_key: true
      t.integer :status
      t.timestamps

      t.index %i[student_id book_id], unique: true
      t.index %i[id student_id book_id], unique: true
      t.check_constraint "status IN (0, 1, 2)", name: "student_books_valid_status"
    end
  end

  def create_student_bookshelf_entries
    create_table :student_bookshelf_entries do |t|
      t.references :student, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :book, null: false, foreign_key: true
      t.references :student_bookshelf, null: false, index: false
      t.references :student_book, null: false, index: { unique: true }
      t.integer :position, null: false
      t.timestamps

      t.index %i[student_id book_id], unique: true
      t.index %i[student_bookshelf_id position id], name: "index_student_bookshelf_entries_on_shelf_and_order"
      t.index %i[id student_id book_id], unique: true, name: "index_student_bookshelf_entries_on_id_student_book"
      t.check_constraint "position > 0", name: "student_bookshelf_entries_positive_position"
    end

    add_foreign_key :student_bookshelf_entries, :student_bookshelves,
                    column: %i[student_bookshelf_id student_id], primary_key: %i[id student_id],
                    name: "fk_student_entries_matching_shelf"
    add_foreign_key :student_bookshelf_entries, :student_books,
                    column: %i[student_book_id student_id book_id], primary_key: %i[id student_id book_id],
                    name: "fk_student_entries_matching_book"
  end

  def create_student_book_stickers
    create_table :student_book_stickers do |t|
      t.references :student_book, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :sticker_definition, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps

      t.index %i[student_book_id sticker_definition_id], unique: true, name: "index_student_book_stickers_on_book_and_sticker"
    end
  end

  def create_student_book_activities
    create_table :student_book_activities do |t|
      t.references :student, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :book, null: false, foreign_key: true, index: false
      t.references :student_bookshelf_entry
      t.string :action, null: false
      t.jsonb :metadata, default: {}, null: false
      t.timestamps

      t.index %i[student_id created_at id], name: "index_student_book_activities_on_student_and_recency"
      t.index %i[book_id created_at id], name: "index_student_book_activities_on_book_and_recency"
      t.check_constraint "jsonb_typeof(metadata) = 'object'", name: "student_book_activities_object_metadata"
      t.check_constraint <<~SQL.squish, name: "student_book_activities_valid_action"
        action IN ('added_to_shelf', 'status_changed', 'status_cleared',
                   'sticker_added', 'sticker_removed', 'bookshelf_entry_updated')
      SQL
    end

    add_foreign_key :student_book_activities, :student_bookshelf_entries,
                    column: %i[student_bookshelf_entry_id student_id book_id], primary_key: %i[id student_id book_id],
                    name: "fk_student_activities_matching_entry"
  end
end
