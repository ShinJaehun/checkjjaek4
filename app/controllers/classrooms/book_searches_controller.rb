module Classrooms
  class BookSearchesController < ContentController
    include BookSearchResults

    def show
      authorize current_student, :manage?, policy_class: StudentLibraryPolicy
      prepare_book_search_results
      @search_origin = helpers.classroom_library_navigation_path(params[:search_origin], @classroom, include_search: false)
      @return_path = classroom_book_search_path(@classroom, query: @query, page: @page, search_origin: @search_origin)
    end

    private

    def classroom_read_scope
      ClassroomFeedPolicy::Scope
    end

    def book_search_actor
      current_student
    end

    def book_search_bookshelves
      current_student.student_bookshelves.default_first
    end

    def book_search_shelf_entries(books)
      current_student.student_bookshelf_entries.where(book_id: books.map(&:id))
        .includes(:student_bookshelf).index_by(&:book_id)
    end
  end
end
