class ClassroomsController < Classrooms::PortalController
  before_action :prepare_feed_response_format, only: %i[index show]
  before_action :find_classroom, only: %i[show manage]

  def index
    authorize Classroom
    posts = policy_scope(ClassroomJjaek).where(classroom_id: Classroom.active.select(:id))
    prepare_classroom_feed(posts) { |cursor| classrooms_path(cursor:) }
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
      @show_history = policy(@classroom).view_history?
      @can_manage = policy(@classroom).manage?
      @can_view_students = policy(@classroom).view_students?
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
    prepare_classroom_feed(posts) { |cursor| classroom_path(@classroom, cursor:, tag: @tag) }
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

  def prepare_classroom_feed(posts)
    @feed_page = FeedPage.new(jjaeks: posts.includes(:classroom, :attached_books, :student,
      user: { avatar_attachment: :blob }), cursor: params[:cursor])
    ids = @feed_page.items.map(&:id)
    @comment_counts = ClassroomComment.where(classroom_jjaek_id: ids).group(:classroom_jjaek_id).count
    likes = ClassroomLike.where(classroom_jjaek_id: ids)
    @like_counts = likes.group(:classroom_jjaek_id).count
    actor = current_student ? { student_id: current_student.id } : { user_id: current_user.id }
    @actor_likes = likes.where(actor).index_by(&:classroom_jjaek_id)
    @feed_next_url = yield(@feed_page.next_cursor) if @feed_page.next_cursor
    render "classrooms/feed_page" if feed_page_request?
  end

  def classroom_params
    params.require(:classroom).permit(:name, :description, :application_purpose, :brand_color)
  end
end
