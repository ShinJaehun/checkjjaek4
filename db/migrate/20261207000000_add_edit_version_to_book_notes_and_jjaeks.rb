class AddEditVersionToBookNotesAndJjaeks < ActiveRecord::Migration[8.1]
  def change
    add_column :book_notes, :edit_version, :bigint, default: 0, null: false
    add_column :jjaeks, :edit_version, :bigint, default: 0, null: false
  end
end
