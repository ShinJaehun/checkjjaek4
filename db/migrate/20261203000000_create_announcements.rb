class CreateAnnouncements < ActiveRecord::Migration[8.1]
  def change
    create_table :announcements do |t|
      t.references :author, null: false, foreign_key: { to_table: :users }
      t.references :group, foreign_key: true
      t.string :title, null: false, limit: 200
      t.text :body, null: false
      t.datetime :published_at
      t.datetime :withdrawn_at
      t.integer :lock_version, default: 0, null: false
      t.timestamps

      t.check_constraint "withdrawn_at IS NULL OR (published_at IS NOT NULL AND withdrawn_at >= published_at)",
        name: "announcements_withdrawal_after_publication"
      t.index %i[published_at id], order: { published_at: :desc, id: :desc },
        where: "published_at IS NOT NULL AND withdrawn_at IS NULL", name: "index_announcements_on_publication_order"
    end

    create_table :announcement_deliveries do |t|
      t.references :announcement, null: false, foreign_key: true, index: false
      t.references :recipient, null: false, foreign_key: { to_table: :users }
      t.index %i[announcement_id recipient_id], unique: true
    end

    add_index :notifications, %i[notifiable_id recipient_id], unique: true,
      where: "notifiable_type = 'Announcement' AND action = 37",
      name: "index_notifications_on_announcement_recipient"
  end
end
