module Classrooms
  class StudentBookshelfPlacementsController < ContentController
    include StudentLibraryContext

    def move
      target = with_student_library_write do
        find_entry
        bookshelf = owned_student_shelf(params[:bookshelf_id])
        before_entry_id = params[:before_entry_id].presence
        @student.student_bookshelf_entries.find(before_entry_id) if before_entry_id
        @entry.move_to_bookshelf!(bookshelf, expected_bookshelf_id: params[:expected_bookshelf_id], before_entry_id:)
        bookshelf
      end

      location = placement_return_path(target.id, tab: "reading")
      notice = t("bookshelf_entries.notices.moved", bookshelf_name: target.name)
      respond_to do |format|
        format.json do
          flash[:notice] = notice
          render json: { location: }
        end
        format.any(:html, :turbo_stream) { redirect_to location, notice:, status: :see_other }
      end
    rescue StudentBookshelfEntry::PlacementConflict
      respond_to_move_error(t("bookshelf_entries.alerts.placement_conflict"), status: :conflict)
    rescue ActiveRecord::RecordInvalid => error
      respond_to_move_error(error.record.errors.full_messages.to_sentence, status: :unprocessable_content)
    rescue ActiveRecord::RecordNotFound
      raise unless request.format.json?

      render json: { error: t("bookshelf_entries.alerts.placement_conflict") }, status: :not_found
    end

    def reorder
      bookshelf = with_student_library_write do
        shelf = owned_student_shelf(params[:bookshelf_id])
        StudentBookshelfEntry.reorder_within!(bookshelf: shelf, ordered_ids: params[:bookshelf_entry_ids],
          previous_ids: params[:previous_bookshelf_entry_ids])
        shelf
      end
      respond_to do |format|
        format.json { head :no_content }
        format.any(:html, :turbo_stream) { redirect_to library_path(bookshelf.id, sort: "manual"), status: :see_other }
      end
    rescue StudentBookshelfEntry::PlacementConflict
      respond_to_reorder_error("placement_conflict", status: :conflict)
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound
      respond_to_reorder_error("reorder_failed", status: :unprocessable_content)
    end

    def bulk_move
      count = with_student_library_write do
        @source = owned_student_shelf(params[:source_bookshelf_id])
        @target = owned_student_shelf(params[:target_bookshelf_id])
        StudentBookshelfEntry.bulk_move_to_bookshelf!(source: @source, target: @target, entry_ids: params[:bookshelf_entry_ids])
      end
      source_id, target_id = if params[:return_to_target_as_source].present? && !organizing?
        [ @target.id, nil ]
      else
        [ @source.id, @target.id ]
      end
      redirect_to transfer_path(source_id, target_id),
        notice: t("bookshelf_entries.notices.bulk_moved", count:, bookshelf_name: @target.name), status: :see_other
    rescue StudentBookshelfEntry::PlacementConflict
      redirect_to transfer_path(params[:source_bookshelf_id]), alert: t("bookshelf_entries.alerts.placement_conflict"), status: :see_other
    rescue ActiveRecord::RecordInvalid
      redirect_to transfer_path(params[:source_bookshelf_id]), alert: t("bookshelf_entries.alerts.bulk_move_failed"), status: :see_other
    end

    def destroy
      with_student_library_write do
        find_entry
        if params[:bookshelf_id].present? && @entry.student_bookshelf_id.to_s != params[:bookshelf_id].to_s
          raise ActiveRecord::RecordNotFound
        end

        @entry.destroy!
      end
      redirect_to placement_return_path(@entry.student_bookshelf_id), notice: t("bookshelf_entries.notices.destroyed"), status: :see_other
    rescue ActiveRecord::RecordNotDestroyed
      redirect_to placement_return_path(@entry.student_bookshelf_id), alert: t("bookshelf_entries.alerts.destroy_failed"), status: :see_other
    end

    def bulk_destroy
      count = with_student_library_write do
        @source = owned_student_shelf(params[:source_bookshelf_id])
        StudentBookshelfEntry.bulk_remove!(source: @source, entry_ids: params[:bookshelf_entry_ids])
      end
      redirect_to transfer_path(@source.id, params[:target_bookshelf_id]),
        notice: t("bookshelf_entries.notices.bulk_destroyed", count:), status: :see_other
    rescue StudentBookshelfEntry::PlacementConflict
      head :not_found
    rescue ActiveRecord::RecordNotDestroyed
      redirect_to transfer_path(@source.id, params[:target_bookshelf_id]),
        alert: t("bookshelf_entries.alerts.bulk_destroy_failed"), status: :see_other
    end

    private

    def find_entry
      raise ActiveRecord::RecordNotFound unless params[:id].to_s.match?(/\A[1-9][0-9]*\z/)

      @entry = @student.student_bookshelf_entries.find(params[:id])
    end

    def placement_return_path(bookshelf_id, tab: nil)
      case params[:return_to]
      when "book"
        return_path = view_context.classroom_library_navigation_path(params[:book_return_to], @classroom)
        classroom_book_path(@classroom, @entry.book_id, return_to: return_path, tab:)
      when "library_transfer"
        transfer_path(params[:source_bookshelf_id].presence || bookshelf_id, params[:target_bookshelf_id])
      else
        library_path(bookshelf_id, sort: params[:sort].presence_in(BookshelfEntry::PROFILE_SORTS))
      end
    end

    def library_path(bookshelf_id, sort:)
      classroom_student_library_path(@classroom, @student, bookshelf_id:, sort:)
    end

    def transfer_path(source_id, target_id = nil)
      classroom_student_library_transfer_path(@classroom, @student, source_bookshelf_id: source_id,
        target_bookshelf_id: (target_id unless organizing?), mode: ("organize" if organizing?))
    end

    def organizing?
      params[:return_to] == "library_organize"
    end

    def respond_to_move_error(message, status:)
      respond_to do |format|
        format.json { render json: { error: message }, status: }
        format.any(:html, :turbo_stream) do
          redirect_to placement_return_path(@entry.student_bookshelf_id, tab: "reading"), alert: message, status: :see_other
        end
      end
    end

    def respond_to_reorder_error(key, status:)
      respond_to do |format|
        format.json { render json: { error: t("bookshelf_entries.alerts.#{key}") }, status: }
        format.any(:html, :turbo_stream) { head status }
      end
    end
  end
end
