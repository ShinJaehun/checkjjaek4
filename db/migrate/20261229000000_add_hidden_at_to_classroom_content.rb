class AddHiddenAtToClassroomContent < ActiveRecord::Migration[8.1]
  def change
    add_column :classroom_jjaeks, :hidden_at, :datetime
    add_column :classroom_comments, :hidden_at, :datetime
  end
end
