module Admin
  class ClassroomsController < ApplicationController
    before_action :find_classroom, only: %i[show content]

    def index
      authorize Classroom, :admin_index?
      scope = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope)
      @inventory_filters = params.permit(*ClassroomContentReturnContext::INVENTORY_KEYS)
      scope = ClassroomInventoryQuery.new(scope, @inventory_filters).call
      @page = InventoryPage.new(scope, page: @inventory_filters[:page], per_page: @inventory_filters[:per_page])
      @classrooms = @page.records.includes(teacher: { avatar_attachment: :blob })
      classroom_ids = @classrooms.map(&:id)
      @active_student_counts = Student.active.where(classroom_id: classroom_ids).group(:classroom_id).count
      @latest_activities = LatestClassroomActivityQuery.new(classroom_ids:).call
    end

    def show
      authorize @classroom, :admin_show?
      @pending_transfer = policy_scope(@classroom.transfer_requests).pending.find_by(requester: current_user)
      @can_investigate_classroom = ClassroomFeedPolicy.new(current_user, @classroom).investigate?
      @active_student_count = @classroom.active_students_count
      @application_operations = %w[approve reject].select do |operation|
        policy(@classroom).public_send("#{operation}?")
      end
    end

    def content
      authorize @classroom, :investigate?, policy_class: ClassroomFeedPolicy
      @active_student_count = @classroom.active_students_count
      @content_inventory = ClassroomContentThreadQuery.new(readable_posts: policy_scope(@classroom.classroom_jjaeks),
        filters: @detail_params.except(:inventory), viewer: current_user).call
      @moderation_return_params = @detail_params.merge(return_to: "admin_classroom_content")
    end

    private

    def find_classroom
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::AdminScope).find(params[:id])
      @detail_params = ClassroomContentReturnContext.filter_params(params)
      @inventory_return_params = @detail_params.fetch(:inventory, {})
    end
  end
end
