module StudentPortal
  class ProfilesController < BaseController
    def show
      authorize current_student
      redirect_to classroom_student_profile_path(current_student.classroom_id, current_student), status: :see_other
    end

    def edit
      authorize current_student, :change_pin?
    end

    def update
      authorize current_student, :change_pin?
      pin = params[:student_pin]
      unless pin.is_a?(String) && pin.match?(/\A[0-9]{4}\z/) && pin == params[:student_pin_confirmation]
        return render_pin_error("student_auth.invalid_new_pin", :unprocessable_content)
      end

      classroom = current_student.classroom
      outcome = classroom.with_lock do
        current_student.with_lock do
          if !valid_student_authentication?(current_student, session[:student_authentication])
            :expired
          else
            change_pin(classroom, pin)
          end
        end
      end

      case outcome
      when :changed, :expired
        reset_session
        redirect_to student_return_path(classroom.id),
                    notice: t(outcome == :changed ? "student_auth.pin_changed_sign_in" : "student_auth.session_ended"), status: :see_other
      when :blocked
        render_pin_error("student_auth.throttled", :too_many_requests)
      else
        render_pin_error("student_auth.invalid_pin", :unprocessable_content)
      end
    end

    private

    def change_pin(classroom, pin)
      limiter = StudentPinAttemptLimiter.new(classroom:, student: current_student, remote_ip: request.remote_ip)
      return :blocked if limiter.blocked?
      unless current_student.authenticates_pin?(params[:current_student_pin])
        return limiter.record_failure! ? :blocked : :invalid
      end

      current_student.replace_pin!(pin)
      StudentManagementEvent.record!(classroom:, actor: current_student, student: current_student, event_type: "pin_changed")
      :changed
    end

    def render_pin_error(message, status)
      flash.now[:alert] = t(message)
      render :edit, formats: :html, status:
    end
  end
end
