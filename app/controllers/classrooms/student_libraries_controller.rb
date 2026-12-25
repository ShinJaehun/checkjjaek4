module Classrooms
  class StudentLibrariesController < ContentController
    include StudentLibraryContext

    before_action :prepare_feed_response_format
    before_action :find_student
    helper_method :transfer_path_for

    def show
      authorize @student, :show?, policy_class: StudentLibraryPolicy
      prepare_student_library
    end

    def transfer
      authorize @student, :manage?, policy_class: StudentLibraryPolicy
      load_student_bookshelves
      @organizing_bookshelf = params[:mode] == "organize" || @profile_bookshelves.one?
      @source_bookshelf = find_shelf_in_library(params[:source_bookshelf_id].presence || params[:bookshelf_id]) ||
        @profile_bookshelves.first
      prepare_transfer_target unless @organizing_bookshelf
      @source_bookshelf_entries = transfer_entries(@source_bookshelf)
    end

    private

    def find_student
      students = policy_scope(@classroom.students, policy_scope_class: StudentLibraryPolicy::Scope)
      @student = students.find(params[:student_id])
      @student.association(:classroom).target = @classroom
    end

    def prepare_transfer_target
      @target_bookshelf = find_shelf_in_library(params[:target_bookshelf_id]) || next_bookshelf_after(@source_bookshelf)
      if @source_bookshelf == @target_bookshelf
        if params[:changed] == "target"
          @source_bookshelf = next_bookshelf_after(@target_bookshelf)
        else
          @target_bookshelf = next_bookshelf_after(@source_bookshelf)
        end
      end
      @target_bookshelf_entries = transfer_entries(@target_bookshelf)
    end

    def next_bookshelf_after(shelf)
      @profile_bookshelves.rotate(@profile_bookshelves.index(shelf) + 1).first
    end

    def transfer_entries(shelf)
      @student.student_bookshelf_entries.where(student_bookshelf: shelf).profile_sorted("manual")
    end

    def transfer_path_for(source_bookshelf:, target_bookshelf:, changed:)
      options = if @organizing_bookshelf
        { mode: "organize", source_bookshelf_id: source_bookshelf.id }
      else
        { source_bookshelf_id: source_bookshelf.id, target_bookshelf_id: target_bookshelf.id, changed: }
      end
      classroom_student_library_transfer_path(@classroom, @student, **options)
    end
  end
end
