module ClassroomLibraryHelper
  def classroom_library_navigation_path(candidate, classroom, include_search: true)
    return unless candidate.is_a?(String) && candidate.start_with?("/") && !candidate.start_with?("//")
    return if candidate.match?(/[\\[:cntrl:]]/)

    uri = URI.parse(candidate)
    return if uri.host || uri.scheme
    return candidate if uri.path == classroom_path(classroom)

    route = Rails.application.routes.recognize_path(uri.path, method: :get)
    return unless route[:classroom_id] == classroom.id.to_s
    return candidate if route.values_at(:controller, :action).in?([
      [ "classrooms/student_libraries", "show" ], [ "classrooms/student_libraries", "transfer" ],
      [ "classrooms/books", "show" ],
      [ "classrooms/books", "lookup" ], [ "classrooms/student_profiles", "show" ],
      [ "classrooms/teacher_profiles", "show" ], [ "classrooms/jjaeks", "show" ]
    ])
    candidate if include_search && route.values_at(:controller, :action) == [ "classrooms/book_searches", "show" ]
  rescue URI::InvalidURIError, ActionController::RoutingError
    nil
  end

  def classroom_book_search_result_path(classroom, book, return_path:)
    if book_id = book[:existing_book_id] || book[:shelved_book_id]
      classroom_book_path(classroom, book_id, return_to: return_path)
    else
      lookup_classroom_books_path(classroom, search_result_token: book[:search_result_token], return_to: return_path)
    end
  end

  def classroom_shelf_error_purpose(classroom, source:)
    "student:#{current_student.id}:classroom:#{classroom.id}:#{source}"
  end
end
