class ConsolidateClassroomDescriptions < ActiveRecord::Migration[8.1]
  def up
    execute <<~'SQL'
      UPDATE classrooms
      SET description = CASE
        WHEN description IS NULL OR btrim(description) = '' THEN application_purpose
        WHEN description = application_purpose OR btrim(application_purpose) = '' THEN description
        ELSE description || E'\n\n' || application_purpose
      END
    SQL
    remove_column :classrooms, :application_purpose, :text
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Classroom descriptions and former application purposes were combined"
  end
end
