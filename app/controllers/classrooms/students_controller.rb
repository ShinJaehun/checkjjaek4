module Classrooms
  class StudentsController < ApplicationController
    before_action :no_store
    before_action :find_classroom
    before_action :authorize_management, except: :index
    before_action :find_student, only: %i[edit update destroy deactivate reactivation reactivate]

    def index
      authorize @classroom, :view_students?
      @can_manage = policy(@classroom).manage_students?
      @can_view_profiles = ClassroomFeedPolicy.new(current_user, @classroom).show?
      @counts = @classroom.students.group(:active).count
      @can_register = @can_manage && @counts.fetch(true, 0) < Classroom::MAX_ACTIVE_STUDENTS
      @students = case @status
      when "active" then @classroom.students.active.in_roster_order
      when "inactive" then @classroom.students.inactive.in_roster_order
      else @classroom.students.order(active: :desc).in_roster_order
      end
      @blocked_student_ids = if @can_manage
        StudentLoginAttempt.currently_blocked.where(classroom: @classroom)
                           .where.not(student_id: nil).distinct.pluck(:student_id)
      else
        []
      end
      if current_user.global_admin?
        @students.load
        StudentManagementEvent.record!(classroom: @classroom, actor: current_user, event_type: "roster_viewed", student_ids: @students.map(&:id))
      end
    end

    def new
      @student = @classroom.students.build
      prepare_registration
    end

    def create
      attributes = params.require(:student).permit(:name, :student_pin)
      @student = @classroom.students.build(name: attributes[:name])
      RegisterStudents.new(@classroom, actor: current_user, names: [ @student.name ], student_pin: attributes[:student_pin].presence).call!
      redirect_to classroom_students_path(@classroom), notice: t("students.notices.created"), status: :see_other
    rescue RegisterStudents::InvalidCount
      @error_message = capacity_error
      prepare_registration
      render :new, formats: :html, status: :unprocessable_content
    rescue ActiveRecord::RecordInvalid => error
      @student = error.record
      prepare_registration
      render :new, formats: :html, status: :unprocessable_content
    rescue ActiveRecord::RecordNotUnique
      @error_message = t("students.errors.number_conflict")
      prepare_registration
      render :new, formats: :html, status: :unprocessable_content
    end

    def edit; end

    def update
      UpdateStudent.new(@student, actor: current_user).call!(student_params)
      redirect_to roster_path, notice: t("students.notices.updated"), status: :see_other
    rescue ActiveRecord::RecordInvalid
      render :edit, formats: :html, status: :unprocessable_content
    rescue ActiveRecord::RecordNotUnique
      @error_message = t("students.errors.number_conflict")
      render :edit, formats: :html, status: :unprocessable_content
    end

    def destroy
      deactivate
    end

    def deactivate
      UpdateStudent.new(@student, actor: current_user).deactivate!
      redirect_to roster_path, notice: t("students.notices.deactivated"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      redirect_to roster_path, alert: error.record.errors.full_messages.to_sentence, status: :see_other
    end

    def reactivation
      return redirect_to roster_path if @student.active?

      prepare_reactivation
    end

    def reactivate
      @submitted_number = params.fetch(:student, ActionController::Parameters.new).permit(:student_number)[:student_number]
      UpdateStudent.new(@student, actor: current_user).reactivate!(student_number: @submitted_number)
      redirect_to roster_path, notice: t("students.notices.reactivated"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      @error_messages = error.record.errors.full_messages
      @student.reload
      prepare_reactivation
      render :reactivation, formats: :html, status: :unprocessable_content
    rescue ActiveRecord::RecordNotUnique
      @error_messages = [ t("students.errors.number_conflict") ]
      @student.reload
      prepare_reactivation
      render :reactivation, formats: :html, status: :unprocessable_content
    end

    private

    def find_classroom
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::StudentManagementScope).find(params[:classroom_id])
      @status = params[:status].presence_in(%w[active inactive all]) || "active"
    end

    def authorize_management
      authorize @classroom, :manage_students?
    end

    def find_student
      @student = @classroom.students.find(params[:id])
    end

    def student_params
      params.require(:student).permit(:name, :student_number).to_h.symbolize_keys
    end

    def roster_path
      classroom_students_path(@classroom, status: @status)
    end

    def capacity_error
      t("students.errors.capacity", maximum: Classroom::MAX_ACTIVE_STUDENTS)
    end

    def prepare_registration
      @remaining_capacity = @classroom.remaining_student_capacity
      @next_number = @classroom.next_student_number
    end

    def prepare_reactivation
      @number_conflict = @classroom.students.active.where.not(id: @student.id).exists?(student_number: @student.student_number)
      default_number = @number_conflict ? @classroom.next_student_number : @student.student_number
      @number_input = @submitted_number.nil? ? default_number : @submitted_number
      @remaining_capacity = @classroom.remaining_student_capacity
    end
  end
end
