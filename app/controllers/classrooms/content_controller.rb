module Classrooms
  class ContentController < PortalController
    before_action :find_readable_classroom

    private

    def find_readable_classroom
      @classroom = policy_scope(Classroom, policy_scope_class: classroom_read_scope).find(params[:classroom_id])
      authorize @classroom, :read?, policy_class: ClassroomFeedPolicy
    end

    def classroom_read_scope
      ClassroomFeedPolicy::ReadScope
    end

    def with_classroom_write
      if current_student
        @classroom.with_lock do
          current_student.with_lock do
            current_student.classroom = @classroom
            unless valid_student_authentication?(current_student, session[:student_authentication])
              raise Pundit::NotAuthorizedError
            end

            pundit_reset!
            yield
          end
        end
      else
        with_active_user_lock do
          @classroom.with_lock do
            pundit_reset!
            yield
          end
        end
      end
    end

    def find_jjaek(lock: false)
      posts = policy_scope(@classroom.classroom_jjaeks)
      posts = posts.lock if lock
      @jjaek = posts.find(params[:jjaek_id] || params[:id])
      @jjaek.association(:classroom).target = @classroom
    end

    def actor_attributes
      current_student ? { student: current_student } : { user: current_user }
    end

    def actor_ids
      current_student ? { student_id: current_student.id } : { user_id: current_user.id }
    end

    def prepare_jjaek_summary
      prepare_classroom_hides(ClassroomJjaek, [ @jjaek ])
      prepare_classroom_reading_states([ @jjaek ])
      @comment_counts = { @jjaek.id => @jjaek.comments.count }
      @like_counts = { @jjaek.id => @jjaek.likes.count }
      @actor_likes = @jjaek.likes.where(actor_ids).index_by(&:classroom_jjaek_id)
    end

    def prepare_comments
      @comments = @jjaek.comments.includes(student: :classroom, user: { avatar_attachment: :blob })
                        .order(:created_at, :id).to_a
      @comments.each { |comment| comment.association(:classroom_jjaek).target = @jjaek }
      prepare_classroom_hides(ClassroomComment, @comments)
      prepare_classroom_moderation_history(@comments)
    end

    def prepare_classroom_moderation_history(records)
      readable = records.select { |record| ClassroomContentModerationPolicy.new(pundit_user, record).view_history? }
      return if readable.empty?

      authorities = ClassroomContentModerationPolicy.new(pundit_user, readable.first).moderation_scope
      actions = ModerationAction.where(target: readable, moderation_authority: authorities)
                                .includes(:actor).order(created_at: :desc, id: :desc)
      @classroom_moderation_history ||= {}
      @classroom_moderation_history[readable.first.class.name] = actions.group_by(&:target_id)
    end

    def user_not_authorized
      head :forbidden
    end
  end
end
