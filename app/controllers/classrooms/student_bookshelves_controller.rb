module Classrooms
  class StudentBookshelvesController < ContentController
    include StudentLibraryContext

    def create
      saved = with_student_library_write do
        @bookshelf = @student.student_bookshelves.build(bookshelf_params)
        @bookshelf.save
      end

      if saved
        redirect_to library_path(@bookshelf), notice: t("bookshelves.notices.created", bookshelf_name: @bookshelf.name),
                    status: :see_other
      else
        render_failure("create", new_bookshelf: @bookshelf)
      end
    end

    def update
      saved = with_student_library_write do
        @bookshelf = owned_student_shelf(params[:id])
        next if @bookshelf.is_default?

        @bookshelf.update(bookshelf_params)
      end

      if saved.nil?
        head :forbidden
      elsif saved
        redirect_to library_path(@bookshelf), notice: t("bookshelves.notices.updated", bookshelf_name: @bookshelf.name),
                    status: :see_other
      else
        render_failure("edit", selected_id: @bookshelf.id, managed_bookshelf: @bookshelf)
      end
    end

    def destroy
      result = with_student_library_write do
        @bookshelf = owned_student_shelf(params[:id])
        next :default_destroy_denied if @bookshelf.is_default?
        next :not_empty if @bookshelf.student_bookshelf_entries.exists?

        @bookshelf.destroy ? :destroyed : :destroy_failed
      end

      if result == :destroyed
        redirect_to library_path, notice: t("bookshelves.notices.destroyed", bookshelf_name: @bookshelf.name), status: :see_other
      else
        redirect_to library_path(@bookshelf), alert: t("bookshelves.alerts.#{result}"), status: :see_other
      end
    rescue ActiveRecord::InvalidForeignKey
      redirect_to library_path(@bookshelf), alert: t("bookshelves.alerts.destroy_failed"), status: :see_other
    end

    def reorder
      with_student_library_write do
        StudentBookshelf.reorder_for!(student: @student, ordered_ids: params[:bookshelf_ids], previous_ids: params[:previous_bookshelf_ids])
      end
      respond_to_reorder
    rescue StudentBookshelf::InvalidOrder, ActiveRecord::RecordInvalid
      respond_to_reorder(alert: t("bookshelves.alerts.order_failed"), status: :unprocessable_content)
    end

    private

    def bookshelf_params
      params.fetch(:bookshelf, {}).permit(:name, :color_key)
    end

    def library_path(bookshelf = nil)
      classroom_student_library_path(@classroom, @student, bookshelf_id: bookshelf&.id,
        sort: params[:sort].presence_in(BookshelfEntry::PROFILE_SORTS))
    end

    def render_failure(mode, **options)
      @bookshelf_management_modal_mode = mode
      prepare_student_library(**options)
      render "classrooms/student_libraries/show", formats: :html, status: :unprocessable_content
    end

    def respond_to_reorder(alert: nil, status: :ok)
      respond_to do |format|
        format.turbo_stream { render_bookshelf_order(alert:, status:) }
        format.html do
          options = params.permit(:bookshelf_id, :sort).to_h.symbolize_keys
          redirect_to classroom_student_library_path(@classroom, @student, **options), alert:, status: :see_other
        end
      end
    end

    def render_bookshelf_order(alert:, status:)
      load_student_bookshelves
      selected = find_shelf_in_library(params[:bookshelf_id]) || @profile_bookshelves.first
      sort = params[:sort].presence_in(BookshelfEntry::PROFILE_SORTS) || "manual"
      context = { bookshelf_id: selected.id, sort: }
      shelf_path = ->(shelf) { classroom_student_library_path(@classroom, @student, bookshelf_id: shelf.id, sort:) }

      render turbo_stream: [
        turbo_stream.replace("library-bookshelf-order-list", partial: "users/libraries/bookshelf_order_list",
          locals: { bookshelves: @profile_bookshelves, context:, alert:, saved: status == :ok, classroom: @classroom }),
        turbo_stream.replace("library-bookshelf-navigation", partial: "users/libraries/bookshelf_navigation",
          locals: { bookshelves: @profile_bookshelves, selected_bookshelf: selected, path_for_bookshelf: shelf_path,
                    bookshelf_entry_counts: @profile_bookshelf_entry_counts })
      ], status:
    end
  end
end
