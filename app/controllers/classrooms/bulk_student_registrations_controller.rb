module Classrooms
  class BulkStudentRegistrationsController < ApplicationController
    before_action :prepare_classroom

    def new
      return if params[:count].blank?

      count = Integer(params[:count].to_s, 10, exception: false)
      if count && count.between?(1, @remaining_capacity)
        @names = Array.new(count, "")
      else
        @error_message = invalid_count_message(@remaining_capacity)
        render :new, formats: :html, status: :unprocessable_content
      end
    end

    def create
      @names = params.fetch(:bulk_student_registration, ActionController::Parameters.new).permit(names: [])[:names] || []
      @registration = RegisterStudents.new(@classroom, actor: current_user, names: @names)
      students = @registration.call!
      redirect_to classroom_students_path(@classroom), notice: t("students.notices.bulk_created", count: students.size), status: :see_other
    rescue RegisterStudents::InvalidCount
      @error_message = invalid_count_message(@classroom.remaining_student_capacity)
      render_failure
    rescue ActiveRecord::RecordInvalid => error
      @error_message = t("students.errors.bulk_failed")
      @row_errors = { @registration.students.index(error.record) => error.record.errors.full_messages }
      render_failure
    rescue ActiveRecord::RecordNotUnique
      @error_message = t("students.errors.number_conflict")
      render_failure
    end

    private

    def prepare_classroom
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::StudentManagementScope).find(params[:classroom_id])
      authorize @classroom, :manage_students?
      prepare_capacity
    end

    def prepare_capacity
      @remaining_capacity = @classroom.remaining_student_capacity
      @next_number = @classroom.next_student_number
    end

    def render_failure
      @names = @names.first(Classroom::MAX_ACTIVE_STUDENTS).presence
      prepare_capacity
      render :new, formats: :html, status: :unprocessable_content
    end

    def invalid_count_message(remaining)
      return t("students.errors.capacity", maximum: Classroom::MAX_ACTIVE_STUDENTS) if remaining.zero?

      t("students.errors.invalid_count", remaining:)
    end
  end
end
