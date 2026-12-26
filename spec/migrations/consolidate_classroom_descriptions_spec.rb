require "rails_helper"
require Rails.root.join("db/migrate/20261226000000_consolidate_classroom_descriptions")

RSpec.describe ConsolidateClassroomDescriptions do
  it "preserves the former purpose and any distinct existing introduction" do
    Classroom.with_connection do |connection|
      connection.transaction(requires_new: true) do
        connection.execute(<<~SQL)
          CREATE TEMPORARY TABLE classrooms (id integer, description text, application_purpose text NOT NULL) ON COMMIT DROP
        SQL
        connection.execute(<<~SQL)
          INSERT INTO pg_temp.classrooms VALUES
            (1, NULL, 'Former purpose'),
            (2, 'Earlier introduction', 'Another purpose'),
            (3, 'Same text', 'Same text')
        SQL

        ActiveRecord::Migration.suppress_messages do
          described_class.new.exec_migration(connection, :up)
        end

        expect(connection.select_values("SELECT description FROM pg_temp.classrooms ORDER BY id")).to eq(
          [ "Former purpose", "Earlier introduction\n\nAnother purpose", "Same text" ]
        )
        connection.execute("DROP TABLE pg_temp.classrooms")
      end
    end
  end
end
