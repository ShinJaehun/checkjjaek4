module Classrooms
  class JjaeksController < ContentController
    include BookAttachmentSelection

    before_action :prepare_feed_response_format, only: %i[show edit]

    def show
      find_jjaek
      authorize @jjaek
      prepare_jjaek_summary
      prepare_classroom_moderation_history([ @jjaek ])
      prepare_comments if params[:comments] == "1"
    end

    def edit
      find_jjaek
      authorize @jjaek
      @edit_version = @jjaek.edit_version
      prepare_attached_books
      render :editor
    end

    def create
      with_classroom_write do
        @jjaek = @classroom.classroom_jjaeks.build(actor_attributes)
        authorize @jjaek

        @unavailable_audience = !assign_recipient
        save_jjaek!(audience_error: ("audience_unavailable" if @unavailable_audience))
        Notification.schedule_classroom_private_content(@jjaek)
      end

      redirect_to @return_path, status: :see_other
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::InvalidForeignKey
      render_invalid_jjaek
    end

    def update
      result = with_classroom_write do
        find_jjaek(lock: true)
        authorize @jjaek
        @edit_version = jjaek_params[:edit_version].to_s
        next :conflict unless @edit_version == @jjaek.edit_version.to_s

        identity_changes = params.require(:classroom_jjaek)
                                 .slice(:target_user_id, :target_student_id, :classroom_id, :user_id, :student_id, :teacher_assignment_version)
        save_jjaek!(audience_error: ("audience_fixed" if identity_changes.keys.any?))
      end

      alert = t("content_edit.conflict") if result == :conflict
      redirect_to classroom_jjaek_path(@classroom, @jjaek), alert:, status: :see_other
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::InvalidForeignKey
      render_invalid_jjaek
    end

    def destroy
      with_classroom_write do
        find_jjaek(lock: true)
        authorize @jjaek
        @jjaek.remove!
      end

      redirect_to classroom_path(@classroom), status: :see_other
    end

    private

    def assign_recipient
      submitted = params.require(:classroom_jjaek).slice(:target_user_id, :target_student_id, :teacher_assignment_version)
      case request.path_parameters[:recipient_profile]
      when "teacher" then assign_teacher_recipient(submitted)
      when "student" then assign_student_recipient(submitted)
      else
        prepare_public_post_paths
        submitted.empty? && params.slice(:recipient_profile, :target_user_id, :target_student_id, :student_id).empty?
      end
    end

    def prepare_public_post_paths
      @form_url = classroom_jjaeks_path(@classroom)
      @return_path = classroom_path(@classroom)
      book_id = request.path_parameters[:book_id]
      return unless book_id

      book = Book.find(book_id)
      @composer_return_path = helpers.classroom_library_navigation_path(params[:return_to], @classroom)
      @form_url = classroom_book_jjaeks_path(@classroom, book)
      @return_path = classroom_book_path(@classroom, book, tab: "jjaeks", return_to: @composer_return_path)
    end

    def assign_teacher_recipient(submitted)
      authorize @classroom, :create_private_jjaek?, policy_class: ClassroomTeacherProfilePolicy
      @form_url = classroom_teacher_profile_jjaeks_path(@classroom)
      @return_path = classroom_teacher_profile_path(@classroom)
      @jjaek.target_user = @classroom.teacher

      !submitted.key?(:target_student_id) && submitted[:target_user_id].to_s == @jjaek.target_user_id.to_s &&
        current_assignment?(submitted)
    end

    def assign_student_recipient(submitted)
      students = policy_scope(@classroom.students, policy_scope_class: ClassroomStudentProfilePolicy::Scope)
      student = students.find(request.path_parameters[:student_id])
      student.association(:classroom).target = @classroom
      authorize student, :create_private_jjaek?, policy_class: ClassroomStudentProfilePolicy
      @form_url = classroom_student_profile_jjaeks_path(@classroom, student)
      @return_path = classroom_student_profile_path(@classroom, student)
      @jjaek.target_student = student

      submitted.except(:teacher_assignment_version).empty? && current_assignment?(submitted)
    end

    def current_assignment?(submitted)
      submitted[:teacher_assignment_version].to_s == @classroom.teacher_assignment_version.to_s
    end

    def save_jjaek!(audience_error: nil)
      @jjaek.content = jjaek_params[:content]
      @jjaek.errors.add(:base, t("classroom_feed.#{audience_error}")) if audience_error
      if params.key?(:selected_books)
        selection = params[:selected_books]
        unless selection.is_a?(Array) && selection.count(&:present?) <= ClassroomJjaek::MAX_ATTACHED_BOOKS &&
            prepare_book_selection(flash_on_error: false)
          @jjaek.errors.add(:attached_books, :invalid, message: t("jjaek_books.invalid_selection"))
          raise ActiveRecord::RecordInvalid, @jjaek
        end
      else
        prepare_attached_books
      end

      raise ActiveRecord::RecordInvalid, @jjaek if audience_error

      @jjaek.save_with_books!(@selected_books)
    end

    def prepare_attached_books
      @selected_books = @jjaek.persisted? ? @jjaek.attached_books.to_a : []
      @selected_book_keys = @selected_books.map { |book| book.id.to_s }
    end

    def render_invalid_jjaek
      prepare_attached_books unless @selected_books
      @jjaek.errors.add(:base, t("classroom_feed.save_failed")) if @jjaek.errors.empty?
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.replace(view_context.dom_id(@jjaek, :composer),
            partial: "classrooms/jjaeks/composer",
            locals: { classroom: @classroom, jjaek: @jjaek, url: @form_url, books: @selected_books,
                      keys: @selected_book_keys, edit_version: @edit_version, return_path: @composer_return_path }), status: :unprocessable_content
        end
        format.html { render :editor, status: :unprocessable_content }
      end
    end

    def jjaek_params
      params.require(:classroom_jjaek).permit(:content, :edit_version)
    end
  end
end
