class AddStudentNotificationParticipants < ActiveRecord::Migration[8.1]
  def change
    add_reference :notifications, :recipient_student, foreign_key: { to_table: :students }, index: false
    add_reference :notifications, :actor_student, foreign_key: { to_table: :students }
    change_column_null :notifications, :recipient_id, true

    remove_check_constraint :notifications,
                            "actor_id IS NOT NULL OR (notifiable_type = 'ClassroomLifecycleEvent' AND action = 45)",
                            name: "notifications_actor_or_classroom_automatic_closure"
    add_check_constraint :notifications, "(recipient_id IS NULL) <> (recipient_student_id IS NULL)",
                         name: "notifications_one_recipient"
    add_check_constraint :notifications, <<~SQL.squish, name: "notifications_valid_actor"
      CASE WHEN notifiable_type = 'ClassroomLifecycleEvent' AND action = 45
        THEN actor_id IS NULL AND actor_student_id IS NULL
        ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)
      END
    SQL
    # Announcement delivery includes the publisher when they are part of the audience.
    add_check_constraint :notifications, <<~SQL.squish, name: "notifications_no_self_notification"
      (recipient_id IS NULL OR actor_id IS NULL OR recipient_id <> actor_id OR
        (notifiable_type = 'Announcement' AND action = 37)) AND
      (recipient_student_id IS NULL OR actor_student_id IS NULL OR recipient_student_id <> actor_student_id)
    SQL

    add_index :notifications, [ :recipient_student_id, :read_at, :created_at ],
              name: "index_notifications_on_student_recipient_and_read_at",
              where: "recipient_student_id IS NOT NULL"
    add_index :notifications, %i[recipient_id recipient_student_id actor_id actor_student_id action notifiable_type notifiable_id],
              unique: true, nulls_not_distinct: true,
              where: "recipient_student_id IS NOT NULL OR actor_student_id IS NOT NULL",
              name: "index_notifications_on_unique_student_event"
  end
end
