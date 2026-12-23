module StudentPortal
  class BaseController < ApplicationController
    SESSION_TTL = 20.minutes

    skip_before_action :reject_suspended_session!, :authenticate_user!
    before_action :protect_authentication_response
    before_action :require_student!
    layout "student_portal"
    helper_method :current_student

    private

    def protect_authentication_response
      no_store
      response.headers["Referrer-Policy"] = "strict-origin"
    end

    def current_student
      @current_student
    end

    def pundit_user
      current_student
    end

    def require_student!
      # Resolving a Devise login also clears any Student context via the Warden hook.
      current_user
      authentication = session[:student_authentication]
      if authentication
        @current_student = Student.includes(:classroom).find_by(id: authentication["student_id"])
        if valid_student_authentication?(@current_student, authentication)
          authentication["last_seen_at"] = Time.current.to_i
          session[:student_authentication] = authentication
          return
        end
      end

      classroom_id = authentication&.fetch("classroom_id", nil)
      session.delete(:student_authentication)
      @current_student = nil
      redirect_to student_return_path(classroom_id), alert: t("student_auth.session_ended"), status: :see_other
    end

    def valid_student_authentication?(student, authentication)
      return false unless student&.active?

      classroom = student.classroom
      student.classroom_id == authentication["classroom_id"] && classroom.student_login_available? &&
        student.session_version == authentication["student_version"] &&
        classroom.session_version == authentication["classroom_version"] &&
        authentication["last_seen_at"].is_a?(Integer) &&
        authentication["last_seen_at"] > SESSION_TTL.ago.to_i
    end

    def student_return_path(classroom_id)
      classroom = Classroom.find_by(id: classroom_id)
      if classroom&.student_login_available?
        public_student_login_path(student_login_token: classroom.student_login_token)
      else
        new_student_session_path
      end
    end
  end
end
