module Classrooms
  class PortalController < StudentPortal::BaseController
    skip_before_action :require_student!
    before_action :authenticate_classroom_actor!
    layout :classroom_layout

    private

    def authenticate_classroom_actor!
      if accepts_student? && session[:student_authentication].present?
        require_student!
      else
        reject_suspended_session!
        authenticate_user! unless performed?
      end
    end

    def accepts_student?
      true
    end

    def pundit_user
      current_student || current_user
    end

    def classroom_layout
      current_student ? "student_portal" : "application"
    end

    def prepare_classroom_feed(posts)
      @feed_page = FeedPage.new(jjaeks: posts.includes(:attached_books, classroom: :teacher,
        student: :classroom, target_student: :classroom, user: { avatar_attachment: :blob },
        target_user: { avatar_attachment: :blob }), cursor: params[:cursor])
      ids = @feed_page.items.map(&:id)
      @comment_counts = ClassroomComment.where(classroom_jjaek_id: ids).group(:classroom_jjaek_id).count
      likes = ClassroomLike.where(classroom_jjaek_id: ids)
      @like_counts = likes.group(:classroom_jjaek_id).count
      actor = current_student ? { student_id: current_student.id } : { user_id: current_user.id }
      @actor_likes = likes.where(actor).index_by(&:classroom_jjaek_id)
      @feed_next_url = yield(@feed_page.next_cursor) if @feed_page.next_cursor
      render "classrooms/feed_page" if feed_page_request?
    end
  end
end
