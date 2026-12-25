class ClassroomsController < Classrooms::PortalController
  before_action :prepare_feed_response_format, only: %i[index show]
  before_action :find_classroom, only: %i[show manage content settings]

  def index
    authorize Classroom
    posts = policy_scope(ClassroomJjaek).where(classroom_id: Classroom.active.select(:id))
    prepare_classroom_feed(posts, cursor: params[:cursor]) { |cursor| classrooms_path(cursor:) }
    return if performed?

    scope = policy_scope(Classroom).order(created_at: :desc, id: :desc)
    @page = Admin::InventoryPage.new(scope, page: params[:page], fixed_per_page: 30)
    @classrooms = @page.records
    @can_apply = policy(Classroom).create?
  end

  def show
    if current_student
      authorize @classroom, :show?, policy_class: ClassroomFeedPolicy
    else
      authorize @classroom
      @show_application_result = @classroom.lifecycle_status.in?(%w[rejected cancelled]) && policy(@classroom).view_history?
    end

    feed_access = ClassroomFeedPolicy.new(pundit_user, @classroom)
    unless feed_access.show?
      raise ActiveRecord::RecordNotFound if params[:cursor].present? || params.key?(:tag)
      return
    end

    @can_write = feed_access.create?
    posts = policy_scope(@classroom.classroom_jjaeks)
    if params.key?(:tag)
      @tag = Tag.canonical_name(params[:tag])
      posts = @tag ? posts.tagged(@tag) : posts.none
    end
    prepare_classroom_feed(posts, cursor: params[:cursor]) { |cursor| classroom_path(@classroom, cursor:, tag: @tag) }
    return if performed?

    @active_students = policy_scope(@classroom.students.active, policy_scope_class: ClassroomStudentProfilePolicy::Scope)
      .in_roster_order.select(:id, :student_number, :avatar_key).to_a
  end

  def manage
    authorize @classroom, :manage?
    @show_history = policy(@classroom).view_history?
    @operations = %w[cancel close].select { |operation| policy(@classroom).public_send("#{operation}?") }
  end

  def content
    authorize @classroom, :manage_content?
  end

  def settings
    authorize @classroom, :view_closed_settings?
    @show_history = true
    @operations = []
    render :manage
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
    classrooms = if current_student
      policy_scope(Classroom, policy_scope_class: ClassroomFeedPolicy::Scope)
    else
      policy_scope(Classroom)
    end
    @classroom = classrooms.find(params[:id])
  end

  def accepts_student?
    action_name == "show"
  end

  def classroom_params
    params.require(:classroom).permit(:name, :description, :application_purpose, :brand_color)
  end
end
