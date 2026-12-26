module Admin
  class ClassroomsController < ApplicationController
    def index
      authorize Classroom, :admin_index?
      scope = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope)
      @inventory_filters = params.permit(:q, :status, :sort, :per_page, :page)
      scope = ClassroomInventoryQuery.new(scope, @inventory_filters).call
      @page = InventoryPage.new(scope, page: @inventory_filters[:page], per_page: @inventory_filters[:per_page])
      @classrooms = @page.records.includes(teacher: { avatar_attachment: :blob })
      classroom_ids = @classrooms.map(&:id)
      @active_student_counts = Student.active.where(classroom_id: classroom_ids).group(:classroom_id).count
      @latest_activities = LatestClassroomActivityQuery.new(classroom_ids:).call
    end

    def show
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope).find(params[:id])
      authorize @classroom, :admin_show?
      @active_student_count = @classroom.active_students_count
      @operations = %w[approve reject suspend_operation restore_operation].select do |operation|
        policy(@classroom).public_send("#{operation}?")
      end
    end
  end
end
