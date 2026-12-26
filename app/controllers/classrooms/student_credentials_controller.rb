require "base64"

module Classrooms
  class StudentCredentialsController < ApplicationController
    before_action :no_store
    before_action :find_classroom
    before_action :restrict_referrer

    def pin
      information = credentials.read_pin!(params.expect(:student_id))
      @student = information.fetch(:student)
      @pin = information.fetch(:pin)
    end

    def edit_pin
      @student = @classroom.students.find(params.expect(:student_id))
    end

    def update_pin
      pin = params[:student_pin]
      unless pin.is_a?(String) && pin.match?(/\A[0-9]{4}\z/)
        @student = @classroom.students.find(params.expect(:student_id))
        @pin_error = t("student_auth.invalid_new_pin")
        return render :edit_pin, formats: :html, status: :unprocessable_content
      end

      credentials.change_pin!(params.expect(:student_id), pin:)
      if turbo_frame_request?
        flash.now[:notice] = t("student_auth.notices.pin_changed")
        render turbo_stream: turbo_stream.update("flash-messages", partial: "shared/flash")
      else
        redirect_to_roster("pin_changed")
      end
    end

    def reset_pin
      credentials.reset_pin!(params.expect(:student_id))
      redirect_to_roster("pin_reset")
    end

    def reset_pins
      credentials.reset_pins!
      redirect_to_roster("pins_reset")
    end

    def unlock
      unlocked = credentials.unlock!(params.expect(:student_id))
      redirect_to_roster(unlocked ? "unlocked" : "not_locked")
    end

    def login_info
      token = credentials.login_token!(event_type: "login_info_viewed")
      @login_url = public_student_login_url(student_login_token: token)
      @qr_data_url = qr_data_url(@login_url)
      @return_to_classroom = return_to_classroom?
      @login_info_back_path = @return_to_classroom ? classroom_path(@classroom) : roster_path
      @roster_status = roster_status
    end

    def qr_download
      token = credentials.login_token!(event_type: "qr_downloaded")
      url = public_student_login_url(student_login_token: token)
      send_data qr_png(url), type: "image/png", disposition: "attachment", filename: "classroom-login-#{@classroom.id}.png"
    end

    def regenerate_token
      credentials.regenerate_token!
      redirect_to(return_to_classroom? ? classroom_path(@classroom) : roster_path,
                  notice: t("student_auth.notices.qr_regenerated"), status: :see_other)
    end

    def download
      information = credentials.login_information!(event_type: "login_information_downloaded")
      url = public_student_login_url(student_login_token: information.fetch(:token))
      package = Axlsx::Package.new
      text_style = package.workbook.styles.add_style(format_code: "@")
      package.workbook.add_worksheet(name: t("student_auth.login_information")) do |sheet|
        sheet.add_row([ t("students.fields.student_number"), t("students.fields.name"), t("student_auth.pin"), t("student_auth.login_url") ])
        information.fetch(:students).each do |student|
          sheet.add_row([ student.fetch(:number), student.fetch(:name), student.fetch(:pin), url ],
                        types: [ :integer, :string, :string, :string ],
                        style: [ 0, text_style, text_style, text_style ], escape_formulas: true)
        end
      end
      send_data package.to_stream.read, type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                disposition: "attachment", filename: "classroom-logins-#{@classroom.id}.xlsx"
    end

    def print_cards
      student_id = params.expect(:student_id) if params.key?(:student_id)
      information = credentials.login_information!(event_type: "login_cards_viewed", student_id:)
      @students = information.fetch(:students)
      @login_url = public_student_login_url(student_login_token: information.fetch(:token))
      @qr_data_url = qr_data_url(@login_url)
      render layout: "student_portal"
    end

    private

    def find_classroom
      @classroom = policy_scope(Classroom, policy_scope_class: ClassroomPolicy::StudentManagementScope).find(params[:classroom_id])
      authorize @classroom, :manage_students?
    end

    def restrict_referrer
      response.headers["Referrer-Policy"] = "strict-origin"
    end

    def credentials
      ManageStudentCredentials.new(@classroom, actor: current_user)
    end

    def redirect_to_roster(message)
      redirect_to roster_path, notice: t("student_auth.notices.#{message}"), status: :see_other
    end

    def roster_path
      classroom_students_path(@classroom, status: roster_status)
    end

    def roster_status
      params[:status].presence_in(%w[active inactive all])
    end

    def return_to_classroom?
      params[:origin] == "classroom" && current_user.teacher? && policy(@classroom).show?
    end

    def qr_png(url)
      RQRCode::QRCode.new(url).as_png(size: 320).to_s
    end

    def qr_data_url(url)
      "data:image/png;base64,#{Base64.strict_encode64(qr_png(url))}"
    end
  end
end
