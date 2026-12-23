class AllowOptionalTeacherQualificationChangeReason < ActiveRecord::Migration[8.1]
  def change
    change_column_null :teacher_qualification_changes, :reason, true, ""
  end
end
