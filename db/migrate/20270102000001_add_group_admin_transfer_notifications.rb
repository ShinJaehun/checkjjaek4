class AddGroupAdminTransferNotifications < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :notifications, <<~SQL.squish, name: "notifications_valid_actor"
      CASE WHEN notifiable_type = 'ClassroomLifecycleEvent' AND action IN (45, 56)
        THEN actor_id IS NULL AND actor_student_id IS NULL
        ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)
      END
    SQL
    add_check_constraint :notifications, <<~SQL.squish, name: "notifications_valid_actor"
      CASE WHEN (notifiable_type = 'ClassroomLifecycleEvent' AND action IN (45, 56))
        OR (notifiable_type = 'GroupAdminTransferEvent' AND action = 62)
        THEN actor_id IS NULL AND actor_student_id IS NULL
        ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)
      END
    SQL
    add_index :notifications, [ :notifiable_id, :recipient_id ], unique: true,
              where: "notifiable_type = 'GroupAdminTransferEvent' AND action = 62",
              name: "index_notifications_on_group_transfer_auto_cancel_recipient"
  end
end
