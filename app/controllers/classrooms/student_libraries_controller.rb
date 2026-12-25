module Classrooms
  class StudentLibrariesController < ContentController
    def show
      students = policy_scope(@classroom.students, policy_scope_class: StudentLibraryPolicy::Scope)
      @student = students.find(params[:student_id])
      @student.association(:classroom).target = @classroom
      authorize @student, :show?, policy_class: StudentLibraryPolicy
      @can_manage_library = StudentLibraryPolicy.new(pundit_user, @student).manage?
      @bookshelves = @student.student_bookshelves.default_first.to_a
      @entries_by_shelf = @student.student_bookshelf_entries.in_position_order
        .includes(:book, student_book: :sticker_definitions).group_by(&:student_bookshelf_id)
    end
  end
end
