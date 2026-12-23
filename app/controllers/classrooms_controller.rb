class ClassroomsController < ApplicationController
  before_action :find_classroom, only: %i[show manage]

  def index
    authorize Classroom
    scope = policy_scope(Classroom).order(created_at: :desc, id: :desc)
    @page = Admin::InventoryPage.new(scope, page: params[:page], fixed_per_page: 30)
    @classrooms = @page.records
    @can_apply = policy(Classroom).create?
  end

  def show
    authorize @classroom
    @show_history = policy(@classroom).view_history?
    @can_manage = policy(@classroom).manage?
    @can_view_students = policy(@classroom).view_students?
  end

  def manage
    authorize @classroom, :manage?
    @show_history = policy(@classroom).view_history?
    @can_view_students = policy(@classroom).view_students?
    @operations = %w[cancel close].select { |operation| policy(@classroom).public_send("#{operation}?") }
  end

  def new
    @classroom = Classroom.new(teacher: current_user)
    authorize @classroom, :create?
  end

  def create
    @classroom = Classroom.new(classroom_params)
    authorize @classroom, :create?
    Classrooms::Apply.new(@classroom, actor: current_user).call!
    redirect_to classroom_path(@classroom), notice: t("classrooms.notices.applied"), status: :see_other
  rescue ActiveRecord::RecordInvalid
    @error_message = t("classrooms.alerts.application_failed")
    render :new, formats: :html, status: :unprocessable_content
  end

  private

  def find_classroom
    @classroom = policy_scope(Classroom).find(params[:id])
  end

  def classroom_params
    params.require(:classroom).permit(:name, :description, :application_purpose, :brand_color)
  end
end
