class AddRestorationOptionsToClassroomTransfers < ActiveRecord::Migration[8.1]
  def change
    add_column :classroom_transfer_requests, :restore_on_acceptance, :boolean, default: false, null: false
    add_check_constraint :classroom_transfer_requests, "NOT restore_on_acceptance OR authority = 'platform'",
                         name: "classroom_transfer_requests_platform_restoration"
    add_column :classrooms, :operation_restoration_requested_at, :datetime
  end
end
