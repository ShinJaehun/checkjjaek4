module Classrooms
  class BookSelectionsController < ContentController
    include BookSearchResults

    def show
      if params[:jjaek_id].present?
        @jjaek = policy_scope(@classroom.classroom_jjaeks).find(params[:jjaek_id])
        authorize @jjaek, :update?
      else
        authorize @classroom, :create?, policy_class: ClassroomFeedPolicy
      end

      prepare_book_search_results
      @choices = (@local_results + @results).filter_map { |result| book_choice(result) }
      render :show, layout: false if turbo_frame_request?
    end

    private

    def book_choice(result)
      book_id = result[:existing_book_id]
      isbn = Book.canonical_isbn_for(result[:isbn])
      url = valid_external_url(result[:url])
      return unless book_id || isbn || url

      {
        key: book_id ? book_id.to_s : "result:#{result.fetch(:search_result_token)}",
        book_id:, isbn:, url:, title: result[:title], authors: result[:authors_text],
        thumbnail: valid_external_url(result[:thumbnail])
      }
    rescue Book::IdentityConflict
      nil
    end

    def book_search_actor
      pundit_user
    end

    def book_search_user
      nil
    end
  end
end
