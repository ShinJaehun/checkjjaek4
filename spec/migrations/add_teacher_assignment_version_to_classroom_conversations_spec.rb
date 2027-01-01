require "rails_helper"
require Rails.root.join("db/migrate/20270101000000_add_teacher_assignment_version_to_classroom_conversations")

RSpec.describe AddTeacherAssignmentVersionToClassroomConversations do
  it "backfills both private directions and keeps mismatched teachers out of the current assignment" do
    Classroom.with_connection do |connection|
      connection.transaction(requires_new: true) do
        connection.execute("CREATE TEMPORARY TABLE classrooms (id bigint, teacher_id bigint) ON COMMIT DROP")
        connection.execute(<<~SQL)
          CREATE TEMPORARY TABLE classroom_jjaeks (
            id bigint, classroom_id bigint, student_id bigint, user_id bigint,
            target_user_id bigint, target_student_id bigint
          ) ON COMMIT DROP
        SQL
        connection.execute("INSERT INTO pg_temp.classrooms VALUES (1, 10)")
        connection.execute(<<~SQL)
          INSERT INTO pg_temp.classroom_jjaeks VALUES
            (1, 1, 20, NULL, 10, NULL),
            (2, 1, NULL, 10, NULL, 20),
            (3, 1, 20, NULL, 11, NULL),
            (4, 1, NULL, 11, NULL, 20),
            (5, 1, 20, NULL, NULL, NULL),
            (6, 1, NULL, 10, NULL, NULL)
        SQL

        ActiveRecord::Migration.suppress_messages do
          described_class.new.exec_migration(connection, :up)
        end

        expect(connection.select_values("SELECT teacher_assignment_version FROM pg_temp.classrooms")).to eq([ 1 ])
        expect(connection.select_values("SELECT teacher_assignment_version FROM pg_temp.classroom_jjaeks ORDER BY id"))
          .to eq([ 1, 1, 0, 0, nil, nil ])
        connection.execute("DROP TABLE pg_temp.classroom_jjaeks, pg_temp.classrooms")
      end
    end
  end
end
