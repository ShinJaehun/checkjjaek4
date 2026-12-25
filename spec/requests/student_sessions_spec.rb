require "rails_helper"

RSpec.describe "Student PIN sessions", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:teacher) { User.create!(name: "Teacher", email: "portal-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "portal-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading classroom", application_purpose: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end
  let!(:student) do
    Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Private student name" ], student_pin: "0074").call!.sole
  end

  def login_path
    public_student_login_path(student_login_token: classroom.reload.student_login_token)
  end

  def login(browser = self, pin: "0074", student_id: student.id)
    browser.post login_path, params: { student_id:, student_pin: pin }
  end

  def change(operation, actor: admin, reason: "Review")
    Classrooms::ChangeLifecycle.new(classroom.reload, actor:, operation:, reason:,
                                    expected_event_id: classroom.lifecycle_events.maximum(:id)).call!
  end

  it "shows only active student numbers and characters before login, masks the path and PIN, and keeps general User routes protected" do
    inactive = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Inactive child" ]).call!.sole
    Classrooms::UpdateStudent.new(inactive, actor: teacher).deactivate!
    get login_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(student.name, inactive.name, student.student_pin)
    expect(response.body).to include("1번", student.avatar_key)
    expect(Nokogiri::HTML(response.body).css("input[name='student_id']").map { |node| node["value"] }).to eq([ student.id.to_s ])
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq("strict-origin")
    expect(Nokogiri::HTML(response.body).at_css("meta[name='referrer']")["content"]).to eq("strict-origin")
    expect(request.filtered_path).to eq("/c/[FILTERED]/login")
    expect(request.filtered_parameters["student_login_token"]).to eq("[FILTERED]")

    login
    expect(response).to redirect_to(classroom_path(classroom))
    expect(request.filtered_parameters["student_pin"]).to eq("[FILTERED]")
    expect(request.session[:student_authentication]).to include("student_id" => student.id, "classroom_id" => classroom.id)
    get student_profile_path
    expect(response).to redirect_to(classroom_student_profile_path(classroom, student))
    follow_redirect!
    expect(response.body).to include(student.name)
    get root_path
    expect(response).to redirect_to(new_user_session_path)
  end

  it "rejects unknown, cross-classroom, inactive and revoked login links and students" do
    other_classroom = Classroom.create!(teacher:, name: "Other", application_purpose: "Read", lifecycle_status: :active, approved_at: Time.current)
    other = Classrooms::RegisterStudents.new(other_classroom, actor: teacher, names: [ "Other" ], student_pin: "0074").call!.sole
    login(student_id: other.id)
    expect(response).to have_http_status(:unprocessable_content)
    expect(request.session[:student_authentication]).to be_nil
    Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!
    login
    expect(response).to have_http_status(:unprocessable_content)
    expect(request.session[:student_authentication]).to be_nil
    get public_student_login_path(student_login_token: "invalid-secret")
    expect(response).to have_http_status(:not_found)
    expect(request.filtered_path).to eq("/c/[FILTERED]/login")
    expect(response.body).not_to include("invalid-secret")
  end

  it "ends the remembered User login on Student sign-in and replaces Student authentication on User sign-in" do
    post user_session_path, params: { user: { email: teacher.email, password: "password123!", remember_me: "1" } }
    expect(teacher.reload.remember_created_at).to be_present
    login
    expect(response).to redirect_to(classroom_path(classroom))
    expect(teacher.reload.remember_created_at).to be_nil
    expect(cookies["remember_user_token"].to_s).to be_empty
    get root_path
    expect(response).to redirect_to(new_user_session_path)
    post user_session_path, params: { user: { email: teacher.email, password: "password123!" } }
    expect(response).to redirect_to(root_path)
    expect(request.session[:student_authentication]).to be_nil
    get student_profile_path
    expect(response).to redirect_to(new_student_session_path)
  end

  it "refreshes the idle TTL and expires after twenty minutes of inactivity" do
    travel_to Time.zone.local(2026, 12, 23, 10) do
      login
    end
    travel_to Time.zone.local(2026, 12, 23, 10, 19) do
      get student_profile_path
      expect(response).to redirect_to(classroom_student_profile_path(classroom, student))
    end
    travel_to Time.zone.local(2026, 12, 23, 10, 39) do
      get student_profile_path
      expect(response).to redirect_to(login_path)
      expect(request.session[:student_authentication]).to be_nil
    end
  end

  it "allows multiple devices, keeps QR regeneration independent of sessions, and logs out only the requesting browser" do
    second_browser = open_session
    login
    expect(response).to redirect_to(classroom_path(classroom))
    login(second_browser)
    second_browser.assert_redirected_to(classroom_path(classroom), status: :see_other)
    expect(second_browser.request.session[:student_authentication]).to be_present
    second_browser.get student_profile_path
    expect(second_browser.request.path).to eq(student_profile_path)
    second_browser.assert_redirected_to(classroom_student_profile_path(classroom, student), status: :see_other)
    old_path = login_path
    version = classroom.session_version
    Classrooms::ManageStudentCredentials.new(classroom, actor: teacher).regenerate_token!
    expect(login_path).not_to eq(old_path)
    expect(classroom.session_version).to eq(version)
    second_browser.get student_profile_path
    second_browser.assert_redirected_to(classroom_student_profile_path(classroom, student), status: :see_other)
    get old_path
    expect(response).to have_http_status(:not_found)
    post old_path, params: { student_id: student.id, student_pin: "0074" }
    expect(response).to have_http_status(:not_found)
    get student_profile_path
    expect(response).to redirect_to(classroom_student_profile_path(classroom, student))
    delete destroy_student_session_path
    expect(response).to redirect_to(login_path)
    expect(response.filtered_location).to eq("[FILTERED]")
    second_browser.get student_profile_path
    second_browser.assert_redirected_to(classroom_student_profile_path(classroom, student), status: :see_other)
  end

  it "invalidates all sessions on teacher PIN reset and continues to reject the old PIN" do
    second_browser = ActionDispatch::Integration::Session.new(Rails.application)
    login
    login(second_browser)
    Classrooms::ManageStudentCredentials.new(classroom, actor: teacher).reset_pin!(student.id)
    get student_profile_path
    expect(response).to redirect_to(login_path)
    second_browser.get student_profile_path
    expect(second_browser.response).to redirect_to(login_path)
    login
    expect(response).to have_http_status(:unprocessable_content)
    login(pin: student.reload.student_pin)
    expect(response).to redirect_to(classroom_path(classroom))
    expect(StudentLoginAttempt.where(student:)).to be_empty
  end

  it "does not permit a Student session to access teacher PIN controls or student management" do
    login
    get classroom_students_path(classroom)
    expect(response).to redirect_to(new_user_session_path)
    post pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(response).to redirect_to(new_user_session_path)
    expect(StudentManagementEvent.where(student:)).to be_empty
  end

  it "invalidates every previous session when a student is deactivated and reactivated without a request in between" do
    second_browser = ActionDispatch::Integration::Session.new(Rails.application)
    login
    login(second_browser)
    operation = Classrooms::UpdateStudent.new(student, actor: teacher)
    operation.deactivate!
    operation.reactivate!
    get student_profile_path
    expect(response).to redirect_to(login_path)
    second_browser.get student_profile_path
    expect(second_browser.response).to redirect_to(login_path)
    login
    expect(response).to redirect_to(classroom_path(classroom))
  end

  it "invalidates sessions when a classroom is suspended and restored without an intervening request" do
    login
    change(:suspend_operation)
    change(:restore_operation)
    get student_profile_path
    expect(response).to redirect_to(login_path)
    login
    expect(response).to redirect_to(classroom_path(classroom))
  end

  it "invalidates sessions after teacher registration revocation and regrant followed by operation restoration" do
    login
    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :revoke, expected_change_id: nil).call!
    Users::ChangeTeacherQualification.new(teacher, actor: admin, action: :grant,
                                          expected_change_id: teacher.teacher_qualification_changes.maximum(:id)).call!
    change(:restore_operation)
    get student_profile_path
    expect(response).to redirect_to(login_path)
  end

  it "invalidates sessions after teacher account suspension and restoration followed by operation restoration" do
    login
    Users::SuspendAccount.new(teacher, actor: admin, public_reason: "other").call!
    Users::RestoreAccount.new(teacher, actor: admin, public_reason: "Restored", expected_action_id: teacher.current_suspension_action.id).call!
    change(:restore_operation)
    get student_profile_path
    expect(response).to redirect_to(login_path)
  end

  it "blocks current sessions and the QR after manual closure" do
    login
    version = classroom.reload.session_version
    change(:close, actor: teacher)
    expect(classroom.reload.session_version).to eq(version + 1)
    get student_profile_path
    expect(response).to redirect_to(new_student_session_path)
    get login_path
    expect(response).to have_http_status(:not_found)
  end

  it "invalidates student sessions through annual closure at the KST boundary" do
    classroom.update!(approved_at: Time.zone.local(2026, 10, 1))
    travel_to Time.zone.local(2027, 3, 1, 0, 1) do
      login
      version = classroom.reload.session_version
      ClassroomAnnualClosureJob.perform_now
      expect(classroom.reload).to be_inactive
      expect(classroom.session_version).to eq(version + 1)
      get student_profile_path
      expect(response).to redirect_to(new_student_session_path)
      get login_path
      expect(response).to have_http_status(:not_found)
    end
  end

  it "requires the current PIN to change it, revokes all sessions, and records the Student actor" do
    second_browser = ActionDispatch::Integration::Session.new(Rails.application)
    login
    login(second_browser)
    patch student_pin_path, params: { current_student_pin: "0000", student_pin: "0042", student_pin_confirmation: "0042" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(student.reload.student_pin).to eq("0074")
    patch student_pin_path, params: { current_student_pin: "0074", student_pin: "0042", student_pin_confirmation: "0042" }
    expect(response).to redirect_to(login_path)
    expect(student.reload.student_pin).to eq("0042")
    expect(StudentManagementEvent.find_by!(event_type: "pin_changed")).to have_attributes(actor_student: student, student:)
    second_browser.get student_profile_path
    expect(second_browser.response).to redirect_to(login_path)
    login(pin: "0042")
    expect(response).to redirect_to(classroom_path(classroom))
  end

  it "clears student failures on successful authentication without clearing the classroom IP aggregate" do
    3.times { login(pin: "0000") }
    expect(StudentLoginAttempt.where(student:).pluck(:failure_count)).to eq([ 3, 3 ])
    login
    expect(response).to redirect_to(classroom_path(classroom))
    expect(StudentLoginAttempt.where(student:)).to be_empty
    expect(StudentLoginAttempt.where(classroom:, student: nil).sole.failure_count).to eq(3)
  end

  it "blocks the fifth failure and releases the block after ten minutes" do
    travel_to Time.zone.local(2026, 12, 23, 10) do
      4.times do
        login(pin: "0000")
        expect(response).to have_http_status(:unprocessable_content)
      end
      login(pin: "0000")
      expect(response).to have_http_status(:too_many_requests)
      login
      expect(response).to have_http_status(:too_many_requests)
      get login_path
      login
      expect(response).to have_http_status(:too_many_requests)
    end
    travel_to Time.zone.local(2026, 12, 23, 10, 11) do
      login
      expect(response).to redirect_to(classroom_path(classroom))
      expect(StudentLoginAttempt.where(student:)).to be_empty
    end
  end
end
