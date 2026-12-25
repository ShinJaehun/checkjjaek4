module Classrooms
  class TeacherProfilesController < ContentController
    before_action :prepare_feed_response_format

    def show
      authorize @classroom, :show?, policy_class: ClassroomTeacherProfilePolicy
      @teacher = @classroom.teacher
      if ClassroomTeacherProfilePolicy.new(pundit_user, @classroom).create_private_jjaek?
        @private_jjaek = ClassroomJjaek.new(target_user: @teacher)
      end

      posts = policy_scope(@classroom.classroom_jjaeks)
      posts = posts.where(user_id: @teacher.id).or(posts.where(target_user_id: @teacher.id))
      prepare_classroom_feed(posts, cursor: params[:cursor]) { |cursor| classroom_teacher_profile_path(@classroom, cursor:) }
    end
  end
end
