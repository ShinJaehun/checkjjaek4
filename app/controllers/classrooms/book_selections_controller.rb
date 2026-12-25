module Classrooms
  class BookSelectionsController < ContentController
    include BookAttachmentSelection
    include BookSearchResults

    before_action :authorize_selection

    def show
      prepare_book_selection
      @query = params[:query].to_s
      @page = 1
      if params[:attachment] == "1"
        prepare_selection_results
        render :show
      else
        render "jjaek_books/index", layout: false
      end
    end

    def create
      return respond_with_selection(status: :unprocessable_content) unless restore_selection_for_change

      book = requested_book
      validate_selected_book!(book)
      unless selected_book?(book)
        if @selected_books.size >= ClassroomJjaek::MAX_ATTACHED_BOOKS
          flash.now[:alert] = t("jjaek_books.limit", count: ClassroomJjaek::MAX_ATTACHED_BOOKS)
          return respond_with_selection(status: :unprocessable_content)
        end

        @selected_books << book
        @selected_book_keys << (book.persisted? ? book.id.to_s : "result:#{params[:search_result_token]}")
      end
      respond_with_selection
    rescue Book::IdentityConflict
      flash.now[:alert] = t("jjaek_books.invalid_selection")
      respond_with_selection(status: :unprocessable_content)
    end

    def destroy
      return respond_with_selection(status: :unprocessable_content) unless restore_selection_for_change

      if (index = @selected_book_keys.index(params[:selection_key]))
        @selected_book_keys.delete_at(index)
        @selected_books.delete_at(index)
      end
      respond_with_selection
    end

    private

    def authorize_selection
      editing_id = params[:jjaek_id].presence || params[:editing_jjaek_id]
      if editing_id.present?
        raise ActiveRecord::RecordNotFound unless editing_id.is_a?(String) && editing_id.match?(/\A[1-9]\d*\z/)

        @jjaek = policy_scope(@classroom.classroom_jjaeks).find(editing_id)
        authorize @jjaek, :update?
        @selection_origin = edit_classroom_jjaek_path(@classroom, @jjaek)
      else
        authorize @classroom, :create?, policy_class: ClassroomFeedPolicy
        @jjaek = @classroom.classroom_jjaeks.build
        @selection_origin = helpers.classroom_library_navigation_path(params[:search_origin], @classroom, include_search: false) ||
          classroom_path(@classroom)
      end
    end

    def restore_selection_for_change
      return false unless prepare_book_selection
      return true if @selected_books.size <= ClassroomJjaek::MAX_ATTACHED_BOOKS

      flash.now[:alert] = t("jjaek_books.limit", count: ClassroomJjaek::MAX_ATTACHED_BOOKS)
      false
    end

    def requested_book
      if params.key?(:book_id)
        id = params[:book_id]
        raise Book::IdentityConflict unless id.is_a?(String) && id.match?(/\A[1-9]\d*\z/) && !params.key?(:search_result_token)

        Book.find_by(id:)
      else
        token = params[:search_result_token]
        raise Book::IdentityConflict unless token.is_a?(String) && token.bytesize <= 16.kilobytes - "result:".bytesize

        attributes = BookSearches::ResultToken.verify(token, user: book_selection_actor)
        Book.find_or_initialize_from_search(attributes) if attributes.present?
      end
    end

    def prepare_selection_results
      @book_selection_context = true
      prepare_book_search_results
      @results.select! do |result|
        result[:existing_book_id] || Book.canonical_isbn_for(result[:isbn]) || valid_external_url(result[:url])
      rescue Book::IdentityConflict
        false
      end
    end

    def respond_with_selection(status: :ok)
      prepare_selection_results
      respond_to do |format|
        format.turbo_stream { render "jjaek_books/update", status: }
        format.html do
          flash.keep(:alert)
          redirect_to classroom_book_selection_path(@classroom, helpers.book_selection_search_params(classroom: @classroom)),
            status: :see_other
        end
      end
    end

    def book_search_actor
      book_selection_actor
    end

    def book_search_user
      nil
    end
  end
end
