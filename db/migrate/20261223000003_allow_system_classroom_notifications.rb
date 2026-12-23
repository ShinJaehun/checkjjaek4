class AllowSystemClassroomNotifications < ActiveRecord::Migration[8.1]
  def change
    change_column_null :notifications, :actor_id, true
    add_check_constraint :notifications,
                         "actor_id IS NOT NULL OR (notifiable_type = 'ClassroomLifecycleEvent' AND action = 45)",
                         name: "notifications_actor_or_classroom_automatic_closure"
    add_index :notifications, [ :notifiable_id, :recipient_id ], unique: true,
              where: "notifiable_type = 'ClassroomLifecycleEvent' AND action = 45",
              name: "index_notifications_on_classroom_automatic_closure_recipient"
  end
end
