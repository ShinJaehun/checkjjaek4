module Classrooms
  module BookDetailContext
    private

    def prepare_classroom_book_detail(selected_tab: params[:tab], cursor: nil)
      @book_return_path = classroom_book_return_path
      @selected_tab = selected_tab == "jjaeks" || cursor.present? ? "jjaeks" : "reading"
      @bookshelves = current_student ? current_student.student_bookshelves.default_first.to_a : []
      @sticker_definitions = StickerDefinition.alphabetical if @bookshelf_entry
      return unless @book.persisted?

      composer = @classroom.classroom_jjaeks.build(actor_attributes)
      @classroom_book_jjaek = composer if policy(composer).create?
      investigating = ClassroomFeedPolicy.new(pundit_user, @classroom).investigate?
      prepare_classroom_book_activities unless investigating || (cursor.present? && feed_page_request?)

      posts = policy_scope(@classroom.classroom_jjaeks).public_posts.where(deleted_at: nil)
        .where(id: ClassroomJjaekBook.where(book_id: @book.id).select(:classroom_jjaek_id))
      prepare_classroom_feed(posts, cursor:) do |next_cursor|
        classroom_book_path(@classroom, @book, return_to: @book_return_path, tab: "jjaeks", cursor: next_cursor)
      end
    end

    def classroom_book_return_path
      helpers.classroom_library_navigation_path(params[:return_to], @classroom)
    end

    def prepare_classroom_book_activities
      @recent_classroom_book_activities = policy_scope(StudentBookActivity)
        .where(book: @book, student_id: @classroom.students.select(:id))
        .includes(:book, student: :classroom).recent.limit(3).to_a
      sticker_ids = @recent_classroom_book_activities.flat_map do |activity|
        metadata = activity.metadata
        Array(metadata["added_sticker_definition_ids"]) + Array(metadata["removed_sticker_definition_ids"]) +
          Array(metadata["sticker_definition_ids"]) + Array(metadata["sticker_definition_id"])
      end
      @classroom_activity_stickers = StickerDefinition.where(id: sticker_ids).index_by(&:id)
    end
  end
end
