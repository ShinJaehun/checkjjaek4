module Classrooms
  class BooksController < ContentController
    def show
      @book = Book.find(params[:id])
      authorize @book
      @bookshelf_entry = current_student&.student_bookshelf_entries&.includes(:student_bookshelf, student_book: :sticker_definitions)&.find_by(book: @book)
      prepare_detail
    end

    def lookup
      authorize current_student, :manage?, policy_class: StudentLibraryPolicy
      @search_result_token = params[:search_result_token]
      if @search_result_token.is_a?(String)
        attributes = BookSearches::ResultToken.verify(@search_result_token, user: current_student)
      end
      return redirect_to_search_error("invalid_result") unless attributes

      @book = Book.find_or_initialize_from_search(attributes)
      authorize @book, :show?
      return redirect_to_search_error("invalid_result") if @book.invalid?
      if @book.persisted?
        return redirect_to classroom_book_path(@classroom, @book, return_to: book_return_path)
      end

      prepare_detail
      render :show
    rescue Book::IdentityConflict
      redirect_to_search_error("identity_conflict")
    end

    private

    def book_return_path
      helpers.classroom_library_navigation_path(params[:return_to], @classroom)
    end

    def prepare_detail
      @book_return_path = book_return_path
      @selected_tab = params[:tab] == "jjaeks" ? "jjaeks" : "reading"
      @bookshelves = current_student&.student_bookshelves&.default_first&.to_a || []
    end

    def redirect_to_search_error(key)
      redirect_to book_return_path || classroom_book_search_path(@classroom),
                  alert: t("book_search.errors.#{key}"), status: :see_other
    end
  end
end
