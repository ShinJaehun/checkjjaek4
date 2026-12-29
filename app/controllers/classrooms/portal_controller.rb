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

    def prepare_classroom_feed(posts, book_activities: nil, cursor: nil)
      @feed_page = FeedPage.new(jjaeks: posts.includes(:attached_books, classroom: :teacher,
        student: :classroom, target_student: :classroom, user: { avatar_attachment: :blob },
        target_user: { avatar_attachment: :blob }), book_activities:, cursor:)
      jjaeks = @feed_page.items.grep(ClassroomJjaek)
      prepare_classroom_hides(ClassroomJjaek, jjaeks)
      prepare_classroom_reading_states(jjaeks)
      ids = jjaeks.map(&:id)
      @comment_counts = ClassroomComment.where(classroom_jjaek_id: ids).group(:classroom_jjaek_id).count
      likes = ClassroomLike.where(classroom_jjaek_id: ids)
      @like_counts = likes.group(:classroom_jjaek_id).count
      actor = current_student ? { student_id: current_student.id } : { user_id: current_user.id }
      @actor_likes = likes.where(actor).index_by(&:classroom_jjaek_id)
      @feed_next_url = yield(@feed_page.next_cursor) if @feed_page.next_cursor
      render "classrooms/feed_page" if cursor.present? && feed_page_request?
    end

    def prepare_classroom_hides(type, records)
      ids = records.select(&:hidden?).map(&:id)
      @classroom_hides ||= {}
      @classroom_hides[type.name] = ids.empty? ? {} : ModerationAction.current_hides(type.name, ids)
    end

    def prepare_classroom_reading_states(jjaeks)
      student_book_pairs = jjaeks.filter_map do |post|
        next if !post.student_id || post.deleted?

        books = post.attached_books.to_a
        [ post.student_id, books.first.id ] if books.one?
      end
      return if student_book_pairs.empty?

      students = policy_scope(Student, policy_scope_class: StudentLibraryPolicy::Scope)
      @classroom_reading_states = StudentBookshelfEntry.where(student_id: students.select(:id))
        .where([ :student_id, :book_id ] => student_book_pairs.uniq)
        .includes(student_book: :sticker_definitions)
        .to_h { |entry| [ [ entry.student_id, entry.book_id ], entry.student_book ] }
    end
  end
end
