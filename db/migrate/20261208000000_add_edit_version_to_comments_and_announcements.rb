class AddEditVersionToCommentsAndAnnouncements < ActiveRecord::Migration[8.1]
  def change
    add_column :comments, :edit_version, :bigint, default: 0, null: false
    add_column :announcements, :edit_version, :bigint, default: 0, null: false
  end
end
