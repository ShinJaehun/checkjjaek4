module Classrooms
  module StudentLibraryContext
    extend ActiveSupport::Concern

    private

    def classroom_read_scope
      return super if action_name == "show"

      ClassroomFeedPolicy::Scope
    end

    def prepare_student_library(selected_id: params[:bookshelf_id], new_bookshelf: nil, managed_bookshelf: nil)
      @can_manage_library = StudentLibraryPolicy.new(pundit_user, @student).manage?
      load_student_bookshelves
      @selected_bookshelf = find_shelf_in_library(selected_id) || @profile_bookshelves.first
      @profile_bookshelf_sort = params[:sort].presence_in(BookshelfEntry::PROFILE_SORTS) ||
        (@can_manage_library ? "manual" : "recent")
      @bookshelf_entries = @student.student_bookshelf_entries.where(student_bookshelf: @selected_bookshelf)
        .profile_sorted(@profile_bookshelf_sort)
      return unless @can_manage_library

      @new_bookshelf = new_bookshelf
      @new_bookshelf ||= @student.student_bookshelves.build if @profile_bookshelves.size < StudentBookshelf::MAX_PER_STUDENT
      @managed_bookshelf = managed_bookshelf || @selected_bookshelf
    end

    def load_student_bookshelves
      @profile_bookshelves = @student.student_bookshelves.default_first.to_a
      @profile_bookshelf_entry_counts = @student.student_bookshelf_entries.group(:student_bookshelf_id).count
    end

    def find_shelf_in_library(id)
      @profile_bookshelves.find { |shelf| shelf.id.to_s == id.to_s }
    end

    def with_student_library_write
      with_classroom_write do
        @student = pundit_user
        authorize @student, :manage?, policy_class: StudentLibraryPolicy
        yield
      end
    end

    def owned_student_shelf(id)
      raise ActiveRecord::RecordNotFound unless id.to_s.match?(/\A[1-9][0-9]*\z/)

      @student.student_bookshelves.find(id)
    end
  end
end
