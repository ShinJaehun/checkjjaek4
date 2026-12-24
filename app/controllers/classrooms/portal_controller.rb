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
  end
end
