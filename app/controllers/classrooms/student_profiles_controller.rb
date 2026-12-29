module Classrooms
  class StudentProfilesController < ContentController
    before_action :prepare_feed_response_format

    def show
      @student = policy_scope(@classroom.students, policy_scope_class: ClassroomStudentProfilePolicy::Scope).find(params[:id])
      @student.association(:classroom).target = @classroom
      authorize @student, :show?, policy_class: ClassroomStudentProfilePolicy
      @can_view_student_library = StudentLibraryPolicy.new(pundit_user, @student).show?

      if ClassroomStudentProfilePolicy.new(pundit_user, @student).create_private_jjaek?
        @private_jjaek = ClassroomJjaek.new(target_student: @student)
      end
      posts = policy_scope(@classroom.classroom_jjaeks)
      posts = posts.where(student_id: @student.id).or(posts.where(target_student_id: @student.id))
      activities = policy_scope(@student.student_book_activities).added_to_shelf
        .includes(:book, student: :classroom)
      prepare_classroom_feed(posts, book_activities: activities, cursor: params[:cursor]) do |cursor|
        classroom_student_profile_path(@classroom, @student, cursor:)
      end
    end
  end
end
