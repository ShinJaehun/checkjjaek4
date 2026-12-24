module Classrooms
  class JjaeksController < ContentController
    include BookSelection

    before_action :prepare_feed_response_format, only: %i[show edit]

    def show
      find_jjaek
      authorize @jjaek
      prepare_jjaek_summary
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
        save_jjaek!
      end

      redirect_to classroom_path(@classroom), status: :see_other
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ActiveRecord::InvalidForeignKey
      render_invalid_jjaek
    end

    def update
      result = with_classroom_write do
        find_jjaek(lock: true)
        authorize @jjaek
        @edit_version = jjaek_params[:edit_version].to_s
        next :conflict unless @edit_version == @jjaek.edit_version.to_s

        save_jjaek!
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

    def save_jjaek!
      @jjaek.content = jjaek_params[:content]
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
            locals: { classroom: @classroom, jjaek: @jjaek, books: @selected_books,
                      keys: @selected_book_keys, edit_version: @edit_version }), status: :unprocessable_content
        end
        format.html { render :editor, status: :unprocessable_content }
      end
    end

    def jjaek_params
      params.require(:classroom_jjaek).permit(:content, :edit_version)
    end

    def book_selection_actor
      pundit_user
    end

    def external_book_selection_token(key)
      key.delete_prefix("result:") if key.start_with?("result:") && key.bytesize <= 16.kilobytes
    end
  end
end
