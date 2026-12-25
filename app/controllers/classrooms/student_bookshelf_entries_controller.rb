module Classrooms
  class StudentBookshelfEntriesController < ContentController
    def create
      attempts ||= 0
      @book_return_path = helpers.classroom_library_navigation_path(params[:return_to], @classroom)
      result = with_classroom_write do
        authorize current_student, :manage?, policy_class: StudentLibraryPolicy
        shelf = selected_bookshelf
        @book = requested_book
        next :invalid_result unless @book
        next :missing_identity if @book.new_record? && @book.canonical_isbn.blank? && @book.external_url.blank?

        @book.save! if @book.new_record?
        @entry = current_student.student_bookshelf_entries.find_or_create_by!(book: @book) do |entry|
          entry.student_bookshelf = shelf
        end
        :saved
      end
      return registration_error(t("book_search.errors.#{result}")) unless result == :saved

      respond_to do |format|
        format.html { redirect_to saved_book_path, status: :see_other }
        format.turbo_stream do
          if params[:bookshelf_entry_source] == "book_search"
            card = search_result_card
            render turbo_stream: turbo_stream.replace(helpers.book_search_result_dom_id(card),
              partial: "book_searches/result_card",
              locals: { book: card, bookshelves: [], classroom: @classroom, return_path: @book_return_path })
          elsif @search_result_attributes
            redirect_to saved_book_path, status: :see_other
          else
            render turbo_stream: turbo_stream.replace("classroom-book-detail", partial: "classrooms/books/detail",
              locals: { classroom: @classroom, book: @book, entry: @entry, selected_tab: "reading",
                        return_path: @book_return_path, bookshelves: [], search_result_token: nil })
          end
        end
      end
    rescue ActiveRecord::RecordNotUnique => error
      raise unless @search_result_attributes && error.message.match?(/index_books_on_(canonical_isbn|external_url)_unique/)
      if attempts.zero? && reusable_book_after_conflict?
        attempts += 1
        retry
      end

      registration_error(t("book_search.errors.identity_conflict"))
    rescue Book::IdentityConflict
      registration_error(t("book_search.errors.identity_conflict"))
    rescue ActiveRecord::RecordInvalid
      registration_error(t("classroom_library.registration_failed"))
    rescue ActiveRecord::RecordNotFound
      raise unless request.format.turbo_stream?

      registration_error(t("classroom_library.registration_failed"), status: :not_found)
    end

    private

    def selected_bookshelf
      form = params[:bookshelf_entry]
      raise ActiveRecord::RecordNotFound unless form.nil? || form.is_a?(ActionController::Parameters)

      shelf_id = form&.[](:bookshelf_id)
      shelves = current_student.student_bookshelves
      return shelves.find_by!(is_default: true) if shelf_id.nil?
      raise ActiveRecord::RecordNotFound unless shelf_id.is_a?(String) && shelf_id.match?(/\A[1-9][0-9]{0,18}\z/)

      shelves.find(shelf_id)
    end

    def requested_book
      if params.key?(:book_id)
        id = params[:book_id]
        return unless id.is_a?(String) && id.match?(/\A[1-9][0-9]{0,18}\z/) && !params.key?(:search_result_token)

        return Book.find(id)
      end

      token = params[:search_result_token]
      return unless token.is_a?(String)

      @search_result_attributes = BookSearches::ResultToken.verify(token, user: current_student)
      Book.find_or_initialize_from_search(@search_result_attributes) if @search_result_attributes
    end

    def search_result_card
      attributes = @search_result_attributes || @book.attributes.symbolize_keys
      {
        existing_book_id: @book.id, bookshelf_entry: @entry,
        search_result_token: params[:search_result_token],
        title: attributes[:title], authors_text: attributes[:authors_text], publisher: attributes[:publisher],
        thumbnail: attributes[:thumbnail], isbn: attributes[:isbn], url: attributes[:external_url],
        contents_excerpt: attributes[:description]
      }
    end

    def reusable_book_after_conflict?
      Book.find_or_initialize_from_search(@search_result_attributes).persisted?
    rescue Book::IdentityConflict
      false
    end

    def saved_book_path
      classroom_book_path(@classroom, @book, tab: "reading", return_to: @book_return_path)
    end

    def registration_error(message, status: :unprocessable_content)
      if request.format.turbo_stream?
        if (target = verified_shelf_error_target)
          return render turbo_stream: turbo_stream.update(target,
            partial: "book_searches/shelf_selection_error", locals: { message: }), status:
        end

        flash.now[:alert] = message
        render turbo_stream: turbo_stream.update("flash-messages", partial: "shared/flash"), status:
      else
        path = if params[:bookshelf_entry_source] == "book_detail" && @book&.persisted?
          classroom_book_path(@classroom, @book, return_to: @book_return_path)
        else
          @book_return_path || classroom_book_search_path(@classroom)
        end
        redirect_to path, alert: message, status: :see_other
      end
    end

    def verified_shelf_error_target
      token = params[:shelf_error_target]
      return unless token.is_a?(String)

      Rails.application.message_verifier("shelf_error_target").verified(token,
        purpose: helpers.classroom_shelf_error_purpose(@classroom, source: params[:bookshelf_entry_source]))
    end
  end
end
