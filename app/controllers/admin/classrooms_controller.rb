module Admin
  class ClassroomsController < ApplicationController
    def index
      authorize Classroom, :admin_index?
      scope = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope)
      scope = scope.where(lifecycle_status: params[:status]) if Classroom.lifecycle_statuses.key?(params[:status])
      @page = InventoryPage.new(scope.order(created_at: :desc, id: :desc), page: params[:page], fixed_per_page: 30)
      @classrooms = @page.records.includes(teacher: { avatar_attachment: :blob })
    end

    def show
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope).find(params[:id])
      authorize @classroom, :admin_show?
      @can_view_students = policy(@classroom).view_students?
      @operations = %w[approve reject suspend_operation restore_operation].select do |operation|
        policy(@classroom).public_send("#{operation}?")
      end
    end
  end
end
