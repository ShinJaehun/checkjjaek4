module BookSearchesHelper
  def book_search_page_path(page, classroom: nil)
    if @book_selection_context
      options = book_selection_search_params(page:, classroom:)
      return classroom ? classroom_book_selection_path(classroom, options) : book_search_path(options)
    end
    return classroom_book_search_path(classroom, query: @query, page: page, search_origin: @search_origin) if classroom

    book_search_path(query: @query, page: page, group_id: @group&.id, search_origin: book_search_origin_path)
  end

  def book_selection_search_params(page: @page, classroom: nil)
    { attachment: 1, query: @query, page: page, selected_books: [ "", *@selected_book_keys ],
      group_id: (@jjaek.group_id unless classroom), target_user_id: (@jjaek.target_user_id unless classroom),
      editing_jjaek_id: @jjaek.id, search_origin: @selection_origin,
      return_to: book_selection_return_path(classroom) }.compact
  end

  def book_selection_return_path(classroom)
    classroom ? classroom_library_navigation_path(params[:return_to], classroom) : validated_jjaek_return_path(params[:return_to])
  end

  def book_selection_limit(classroom)
    classroom ? ClassroomJjaek::MAX_ATTACHED_BOOKS : Jjaek::MAX_ATTACHED_BOOKS
  end

  def book_selection_result_isbn(book)
    Book.canonical_isbn_for(book[:isbn])
  rescue Book::IdentityConflict
    nil
  end

  def book_selection_result_selected?(result)
    @selected_books.any? do |book|
      (result[:existing_book_id].present? && book.id == result[:existing_book_id]) ||
        (book.canonical_isbn.present? && book.canonical_isbn == book_selection_result_isbn(result)) ||
        (book.external_url.present? && book.external_url == result[:url])
    end
  end

  def book_search_result_dom_id(book)
    return "book_search_result_stored_#{book[:existing_book_id]}" if book[:existing_book_id].present? && book[:search_result_token].blank?

    identifier = book[:isbn].presence || book[:external_url].presence || book[:url].presence || book[:title].to_s

    "book_search_result_#{Digest::SHA256.hexdigest(identifier)[0, 12]}"
  end

  def signed_shelf_error_target(target, source:, classroom: nil)
    purpose = classroom ? classroom_shelf_error_purpose(classroom, source:) : "user:#{current_user.id}:#{source}"
    Rails.application.message_verifier("shelf_error_target").generate(
      target, purpose:
    )
  end

  def book_search_entry_origin_path
    controller_path == "book_searches" ? book_search_origin_path : validated_jjaek_return_path(request.fullpath)
  end

  def book_search_origin_path
    validated_jjaek_return_path(params[:search_origin], include_search_origin: false)
  end

  def book_search_result_path(book, group_id: nil, return_path:)
    existing_id = book[:existing_book_id] || book[:shelved_book_id]
    options = { group_id: group_id, return_to: return_path }
    return book_path(existing_id, options) if existing_id.present?

    lookup_books_path(options.merge(search_result_token: book[:search_result_token]))
  end

  def book_search_return_path
    validated_jjaek_return_path(book_search_path(query: @query, page: @page, group_id: @group&.id,
                                              search_origin: book_search_origin_path))
  end
end
