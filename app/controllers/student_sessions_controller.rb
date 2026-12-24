class StudentSessionsController < StudentPortal::BaseController
  skip_before_action :require_student!
  before_action :load_classroom, only: %i[new create]

  def new
    load_students if @classroom
  end

  def create
    return render_invalid_link unless @classroom

    authentication = nil
    blocked = false
    valid_link = false
    @classroom.with_lock do
      valid_link = valid_login_link?
      next unless valid_link

      student = @classroom.students.active.lock.find_by(id: params[:student_id].to_s)
      limiter = StudentPinAttemptLimiter.new(classroom: @classroom, student:, remote_ip: request.remote_ip)
      if limiter.blocked?
        blocked = true
      elsif student&.authenticates_pin?(params[:student_pin])
        limiter.reset!
        authentication = {
          "student_id" => student.id,
          "classroom_id" => @classroom.id,
          "student_version" => student.session_version,
          "classroom_version" => @classroom.session_version,
          "last_seen_at" => Time.current.to_i
        }
      else
        blocked = limiter.record_failure!
      end
    end
    return render_invalid_link unless valid_link

    if authentication
      current_user
      sign_out(:user)
      cookies.delete("remember_user_token", **Devise::Controllers::Rememberable.cookie_values)
      reset_session
      session[:student_authentication] = authentication
      redirect_to classroom_path(@classroom), status: :see_other
    else
      load_students
      flash.now[:alert] = t(blocked ? "student_auth.throttled" : "student_auth.invalid_pin")
      render :new, formats: :html, status: blocked ? :too_many_requests : :unprocessable_content
    end
  end

  def destroy
    current_user
    classroom_id = session[:student_authentication]&.fetch("classroom_id", nil)
    reset_session if session[:student_authentication].present?
    redirect_to student_return_path(classroom_id), notice: t("student_auth.signed_out"), status: :see_other
  end

  private

  def load_classroom
    return unless params[:student_login_token]

    token = params[:student_login_token].to_s
    @classroom = Classroom.find_by(student_login_token: token) if token.match?(/\A[A-Za-z0-9_-]{43}\z/)
    render_invalid_link unless valid_login_link?
  end

  def valid_login_link?
    @classroom&.student_login_available? &&
      ActiveSupport::SecurityUtils.secure_compare(@classroom.student_login_token, params[:student_login_token].to_s)
  end

  def load_students
    @students = @classroom.students.active.in_roster_order.select(:id, :student_number, :avatar_key)
  end

  def render_invalid_link
    render :invalid_link, formats: :html, status: :not_found
  end
end
