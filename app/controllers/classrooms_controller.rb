class ClassroomsController < Classrooms::PortalController
  before_action :prepare_feed_response_format, only: %i[index show]
  before_action :find_classroom, only: %i[show edit update content]

  def index
    authorize Classroom
    posts = policy_scope(ClassroomJjaek).where(classroom_id: Classroom.active.select(:id))
    prepare_classroom_feed(posts, cursor: params[:cursor]) { |cursor| classrooms_path(cursor:) }
    return if performed?

    scope = policy_scope(Classroom).order(created_at: :desc, id: :desc)
    @page = Admin::InventoryPage.new(scope, page: params[:page], fixed_per_page: 30)
    @classrooms = @page.records
    @can_apply = policy(Classroom).create?
    prepare_received_transfers
  end

  def show
    feed_access = ClassroomFeedPolicy.new(pundit_user, @classroom)
    @investigating = feed_access.investigate?
    if current_student || @investigating
      authorize @classroom, :read?, policy_class: ClassroomFeedPolicy
    else
      authorize @classroom
      @can_view_login_info = current_user.teacher? && policy(@classroom).manage_students?
      @show_application_result = @classroom.lifecycle_status.in?(%w[rejected cancelled]) && policy(@classroom).view_history?
    end

    @can_read_classroom_content = feed_access.read?
    unless @can_read_classroom_content
      raise ActiveRecord::RecordNotFound if params[:cursor].present? || params.key?(:tag)
      return
    end

    @can_write = feed_access.create?
    posts = policy_scope(@classroom.classroom_jjaeks)
    if params.key?(:tag)
      @tag = Tag.canonical_name(params[:tag])
      posts = @tag ? posts.tagged(@tag).where(hidden_at: nil) : posts.none
    end
    prepare_classroom_feed(posts, cursor: params[:cursor]) { |cursor| classroom_path(@classroom, cursor:, tag: @tag) }
    return if performed?

    @active_students = policy_scope(@classroom.students.active, policy_scope_class: ClassroomStudentProfilePolicy::Scope)
      .in_roster_order.select(:id, :student_number, :avatar_key, :name).to_a
  end

  def edit
    authorize @classroom
    prepare_settings
  end

  def update
    authorize @classroom
    attributes = params.require(:classroom).permit(:name, :description)
    current_user.with_lock("FOR NO KEY UPDATE") do
      @classroom.with_lock do
        authorize @classroom, :update?
        @classroom.update!(attributes)
      end
    end
    redirect_to @classroom, notice: t("classrooms.notices.information_updated"), status: :see_other
  rescue ActiveRecord::RecordInvalid
    @classroom.assign_attributes(attributes)
    prepare_settings
    render :edit, formats: :html, status: :unprocessable_content
  end

  def content
    authorize @classroom, :manage_content?
    filters = ClassroomContentReturnContext.filter_params(params).except(:per_page, :inventory)
    @content_inventory = ClassroomContentThreadQuery.new(readable_posts: policy_scope(@classroom.classroom_jjaeks),
      filters:, viewer: current_user).call
    @moderation_return_params = filters.merge(return_to: "classroom_content")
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

  def prepare_settings
    access = policy(@classroom)
    @show_history = access.view_history?
    @can_update_information = access.update?
    @can_read_classroom_content = ClassroomFeedPolicy.new(current_user, @classroom).show?
    @can_cancel = access.cancel?
    @can_close = access.close?
    @pending_transfer = policy_scope(@classroom.transfer_requests).pending.find_by(requester: current_user)
  end

  def prepare_received_transfers
    requests = policy_scope(ClassroomTransferRequest).pending.where(target_teacher: current_user)
      .includes(:requester, classroom: :teacher)
      .order(created_at: :desc, id: :desc)
    @received_transfers = Admin::InventoryPage.new(requests, page: params[:received_page], fixed_per_page: 10)
    return if @received_transfers.total_count.zero?

    no_store
    classroom_ids = @received_transfers.records.map(&:classroom_id)
    @transfer_student_counts = Student.where(classroom_id: classroom_ids).group(:classroom_id).count
  end

  def find_classroom
    classrooms = if action_name == "show" && (current_student || current_user&.global_admin?)
      policy_scope(Classroom, policy_scope_class: ClassroomFeedPolicy::ReadScope)
    else
      policy_scope(Classroom)
    end
    @classroom = classrooms.find(params[:id])
  end

  def accepts_student?
    action_name == "show"
  end

  def classroom_params
    params.require(:classroom).permit(:name, :description, :brand_color)
  end
end
