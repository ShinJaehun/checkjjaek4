class LimitGlobalAdminToOneUser < ActiveRecord::Migration[8.1]
  def up
    # Keep the preflight and index creation in the same write lock.
    execute "LOCK TABLE users IN SHARE MODE"
    admins = connection.select_all(<<~SQL).to_a
      SELECT id, withdrawn_at, suspended_at, teacher
      FROM users
      WHERE global_admin
      ORDER BY id
    SQL

    if admins.many?
      ids = admins.pluck("id").join(", ")
      raise "Multiple Global Admin accounts found (user IDs: #{ids}). Resolve the conflict before retrying."
    end

    if (admin = admins.first)
      if admin["withdrawn_at"] || admin["suspended_at"]
        raise "Global Admin user ID #{admin.fetch("id")} is withdrawn or suspended. Resolve the account state before retrying."
      end

      if ActiveRecord::Type::Boolean.new.cast(admin["teacher"])
        say "Global Admin user ID #{admin.fetch("id")} retains a legacy Teacher qualification."
      end
      report_legacy_roles(admin.fetch("id"))
    end

    add_index :users, :global_admin, unique: true, where: "global_admin",
              name: "index_users_on_single_global_admin"
  end

  def down
    remove_index :users, name: "index_users_on_single_global_admin"
  end

  private

  def report_legacy_roles(user_id)
    [
      [ "group_memberships", "user_id" ],
      [ "groups", "group_admin_id" ],
      [ "classrooms", "teacher_id" ]
    ].each do |table, column|
      count = connection.select_value("SELECT COUNT(*) FROM #{table} WHERE #{column} = #{Integer(user_id)}")
      say "Global Admin user ID #{user_id} retains #{count} legacy #{table} rows." if count.to_i.positive?
    end
  end
end
