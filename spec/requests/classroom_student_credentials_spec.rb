require "rails_helper"
require "zip"

RSpec.describe "Classroom student credentials", type: :request do
  let(:teacher) { User.create!(name: "Teacher", email: "credentials-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "credentials-admin@example.com", password: "password123!", global_admin: true) }
  let(:other) { User.create!(name: "Other", email: "credentials-other@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", description: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let!(:student) { Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "=1+1" ], student_pin: "0097").call!.sole }

  def fail_student_pin
    classroom.with_lock do
      limiter = StudentPinAttemptLimiter.new(classroom:, student:, remote_ip: "203.0.113.10")
      5.times { limiter.record_failure! }
    end
  end

  it "shows the teacher QR entry in the title card and returns to the authorized source" do
    sign_in teacher
    get classroom_path(classroom)
    card = Nokogiri::HTML(response.body).at_css("[data-classroom-title-card]")
    form = card.at_css("form[action='#{login_info_classroom_student_credentials_path(classroom)}']")
    expect(form.at_css("input[name='origin']")["value"]).to eq("classroom")
    expect(card.to_html).not_to include(classroom.reload.student_login_token)

    post login_info_classroom_student_credentials_path(classroom), params: { origin: "classroom" }
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[data-back-link]")["href"]).to eq(classroom_path(classroom))
    expect(page.at_css("input#login_url")["value"]).to include(classroom.student_login_token)

    get classroom_students_path(classroom, status: "all")
    form = Nokogiri::HTML(response.body).at_css("form[action='#{login_info_classroom_student_credentials_path(classroom)}']")
    expect(form.at_css("input[name='status']")["value"]).to eq("all")
    post login_info_classroom_student_credentials_path(classroom),
         params: { origin: "https://example.com", return_to: "https://example.com", status: "all" }
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(classroom_students_path(classroom, status: "all"))

    patch regenerate_token_classroom_student_credentials_path(classroom), params: { origin: "classroom" }
    expect(response).to redirect_to(classroom_path(classroom))
  end

  it "does not expose the QR entry or token to students or in a classroom that cannot be managed" do
    post public_student_login_path(student_login_token: classroom.reload.student_login_token),
         params: { student_id: student.id, student_pin: "0097" }
    expect(response).to redirect_to(classroom_path(classroom))
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(I18n.t("student_auth.login_info"), classroom.student_login_token)
    post login_info_classroom_student_credentials_path(classroom), params: { origin: "classroom" }
    expect(response).to redirect_to(new_user_session_path)

    sign_in teacher
    pending = Classroom.create!(teacher:, name: "Pending classroom")
    get classroom_path(pending)
    expect(response.body).not_to include(I18n.t("student_auth.login_info"))
    post login_info_classroom_student_credentials_path(pending), params: { origin: "classroom" }
    expect(response).to redirect_to(root_path)

    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    get classroom_path(classroom)
    expect(response.body).not_to include(I18n.t("student_auth.login_info"), classroom.student_login_token)
    post login_info_classroom_student_credentials_path(classroom), params: { origin: "classroom" }
    expect(response).to redirect_to(root_path)

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    get classroom_path(classroom)
    expect(response.body).not_to include(I18n.t("student_auth.login_info"), classroom.student_login_token)
    post login_info_classroom_student_credentials_path(classroom), params: { origin: "classroom" }
    expect(response).to redirect_to(root_path)
  end

  it "only reveals an individual PIN on an explicit authorized request and audits it without storing credentials" do
    sign_in teacher
    get classroom_students_path(classroom)
    expect(response.body).not_to include("0097")
    expect(response.body).to include("PIN 조회")
    post pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("0097")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq("strict-origin")
    expect(Nokogiri::HTML(response.body).at_css("meta[name='referrer']")["content"]).to eq("strict-origin")
    frame = Nokogiri::HTML(response.body).at_css("turbo-frame#classroom_student_pin")
    expect(frame.text).to include(student.name, "1번", "0097")
    expect(frame.at_css("img")["src"]).to include(student.avatar_key)
    event = StudentManagementEvent.find_by!(event_type: "pin_viewed")
    expect(event).to have_attributes(classroom:, student:, actor: teacher)
    expect(event.attributes.keys & %w[student_pin pin student_login_token token]).to be_empty
  end

  it "lets the admin register, edit, deactivate, reactivate and change PINs while auditing each operation" do
    sign_in admin
    post classroom_students_path(classroom), params: { student: { name: "New reader", student_pin: "invalid" } }
    expect(response).to redirect_to(classroom_students_path(classroom))
    added = classroom.students.find_by!(name: "New reader")
    expect(added.student_pin).to match(/\A[0-9]{4}\z/)
    patch classroom_student_path(classroom, added), params: { student: { name: "Updated reader", student_number: 3 } }
    expect(added.reload.name).to eq("Updated reader")
    patch deactivate_classroom_student_path(classroom, added)
    expect(added.reload).to be_inactive
    patch reactivate_classroom_student_path(classroom, added), params: { student: { student_number: 3 } }
    expect(added.reload).to be_active
    patch update_pin_classroom_student_credentials_path(classroom), params: { student_id: added.id, student_pin: "0009" }
    expect(added.reload.student_pin).to eq("0009")
    expect(StudentManagementEvent.where(classroom:, actor: admin).pluck(:event_type)).to include(
      "students_registered", "student_updated", "student_deactivated", "student_reactivated", "pin_changed"
    )
  end

  it "returns PIN validation failure to the frame and sends the existing success notice after saving" do
    sign_in teacher
    headers = { "Turbo-Frame" => "classroom_student_pin", "Accept" => "text/vnd.turbo-stream.html, text/html" }
    get edit_pin_classroom_student_credentials_path(classroom, student_id: student.id), headers: headers
    expect(response).to have_http_status(:ok)
    frame = Nokogiri::HTML(response.body).at_css("turbo-frame#classroom_student_pin")
    expect(frame.text).to include(student.name, "1번")
    expect(frame.to_html).not_to include("0097")

    version = student.session_version
    patch update_pin_classroom_student_credentials_path(classroom), params: { student_id: student.id, student_pin: "bad-pin" }, headers: headers
    expect(response).to have_http_status(:unprocessable_content)
    frame = Nokogiri::HTML(response.body).at_css("turbo-frame#classroom_student_pin")
    expect(frame.at_css("[role='alert']").text).to include(I18n.t("student_auth.invalid_new_pin"))
    expect(response.body).not_to include("bad-pin")
    expect(student.reload).to have_attributes(student_pin: "0097", session_version: version)
    expect(StudentManagementEvent.where(student:, event_type: "pin_changed")).to be_empty

    patch update_pin_classroom_student_credentials_path(classroom), params: { student_id: student.id, student_pin: "1280" }, headers: headers
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include('target="flash-messages"', I18n.t("student_auth.notices.pin_changed"))
    expect(response.body).not_to include("1280")
    expect(student.reload).to have_attributes(student_pin: "1280", session_version: version + 1)
    expect(StudentManagementEvent.where(student:, actor: teacher, event_type: "pin_changed")).to exist
  end

  it "lets the admin bulk register and assigns a separate generated PIN to each student" do
    sign_in admin
    expect {
      post classroom_bulk_student_registrations_path(classroom), params: { bulk_student_registration: { names: [ "First", "Second" ] } }
    }.to change(Student, :count).by(2)
    expect(response).to redirect_to(classroom_students_path(classroom))
    added = classroom.students.where(name: [ "First", "Second" ]).to_a
    expect(added.map(&:student_pin)).to all(match(/\A[0-9]{4}\z/))
    expect(StudentManagementEvent.find_by!(event_type: "students_registered").student_ids).to match_array(added.map(&:id))
  end

  it "supports admin read-only roster access in suspended and closed classrooms and denies credential requests in both" do
    sign_in admin
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(student.name)
    expect(response.body).not_to include("PIN 조회", "학생 추가", "로그인 정보 Excel 다운로드")
    post pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(response).to redirect_to(root_path)
    patch update_pin_classroom_student_credentials_path(classroom), params: { student_id: student.id, student_pin: "1111" }
    expect(response).to redirect_to(root_path)
    post download_classroom_student_credentials_path(classroom)
    expect(response).to redirect_to(root_path)
    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    post login_info_classroom_student_credentials_path(classroom)
    expect(response).to redirect_to(root_path)
    post print_cards_classroom_student_credentials_path(classroom)
    expect(response).to redirect_to(root_path)
    expect(student.reload.student_pin).to eq("0097")
    expect(StudentManagementEvent.where(classroom:).where.not(event_type: "roster_viewed")).to be_empty
  end

  it "denies a different teacher and prevents submitting a student ID from another classroom" do
    sign_in other
    post pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(response).to have_http_status(:not_found)
    other_classroom = Classroom.create!(teacher: other, name: "Other classroom", description: "Read", lifecycle_status: :active, approved_at: Time.current)
    sign_in admin
    patch update_pin_classroom_student_credentials_path(other_classroom), params: { student_id: student.id, student_pin: "1234" }
    expect(response).to have_http_status(:not_found)
    expect(student.reload.student_pin).to eq("0097")
    expect(StudentManagementEvent.where(student:)).to be_empty
  end

  it "shows unlock only for a blocked student and resets student counters independently of the classroom IP counter" do
    sign_in teacher
    get classroom_students_path(classroom)
    expect(response.body).not_to include("로그인 제한 해제")
    fail_student_pin
    get classroom_students_path(classroom)
    expect(response.body).to include("로그인 제한 해제")
    post pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(StudentLoginAttempt.where(student:).currently_blocked).to exist
    patch unlock_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(StudentLoginAttempt.where(student:)).to be_empty
    expect(StudentLoginAttempt.where(classroom:, student: nil).sole.failure_count).to eq(5)
    expect(StudentManagementEvent.where(student:, actor: teacher, event_type: "login_unlocked")).to exist
    get classroom_students_path(classroom)
    expect(response.body).not_to include("로그인 제한 해제")
  end

  it "resets individual and all active PINs, keeping inactive student credentials and session versions" do
    active = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Active" ], student_pin: "0005").call!.sole
    inactive = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Inactive" ], student_pin: "0006").call!.sole
    Classrooms::UpdateStudent.new(inactive, actor: teacher).deactivate!
    inactive_version = inactive.reload.session_version
    sign_in admin
    patch reset_pin_classroom_student_credentials_path(classroom), params: { student_id: student.id }
    expect(student.reload.student_pin).not_to eq("0097")
    pin = student.student_pin
    version = student.session_version
    patch reset_pins_classroom_student_credentials_path(classroom)
    expect(student.reload.student_pin).not_to eq(pin)
    expect(student.session_version).to eq(version + 1)
    expect(active.reload.student_pin).not_to eq("0005")
    expect(inactive.reload).to have_attributes(student_pin: "0006", session_version: inactive_version)
    expect(StudentManagementEvent.find_by!(event_type: "pins_reset").student_ids).to contain_exactly(student.id, active.id)
  end

  it "provides QR, Excel and printable cards only on explicit requests, keeping PIN zeros and Excel data as text" do
    second = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Second" ], student_pin: "0006").call!.sole
    inactive = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Inactive" ]).call!.sole
    Classrooms::UpdateStudent.new(inactive, actor: teacher).deactivate!
    Classrooms::UpdateStudent.new(second, actor: teacher).call!(name: second.name, student_number: 8)
    sign_in admin

    post login_info_classroom_student_credentials_path(classroom)
    expect(response.body).to include("data:image/png;base64,", classroom.student_login_token)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq("strict-origin")
    expect(Nokogiri::HTML(response.body).at_css("meta[name='referrer']")["content"]).to eq("strict-origin")
    post qr_download_classroom_student_credentials_path(classroom)
    expect(response.media_type).to eq("image/png")
    expect(response.body.b).to start_with("\x89PNG".b)
    post download_classroom_student_credentials_path(classroom)
    expect(response.media_type).to eq("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(response.headers["Referrer-Policy"]).to eq("strict-origin")
    Zip::File.open_buffer(response.body) do |zip|
      sheet = Nokogiri::XML(zip.read("xl/worksheets/sheet1.xml")).remove_namespaces!
      expect(sheet.xpath("//f")).to be_empty
      expect(sheet.xpath("//row").size).to eq(3)
      expect(sheet.at_xpath("//c[@r='A2']/v").text).to eq("1")
      expect(sheet.at_xpath("//c[@r='A3']/v").text).to eq("8")
      pin_cell = sheet.at_xpath("//c[@r='C2']")
      name_cell = sheet.at_xpath("//c[@r='B2']")
      expect(pin_cell["t"]).to be_in(%w[inlineStr s])
      if pin_cell["t"] == "s"
        strings = Nokogiri::XML(zip.read("xl/sharedStrings.xml")).remove_namespaces!.xpath("//si").map(&:text)
        expect(strings.fetch(pin_cell.at_xpath("v").text.to_i)).to eq("0097")
        expect(strings.fetch(name_cell.at_xpath("v").text.to_i)).to include("=1+1")
      else
        expect(pin_cell.at_xpath("is/t").text).to eq("0097")
        expect(name_cell.at_xpath("is/t").text).to include("=1+1")
      end
    end
    post print_cards_classroom_student_credentials_path(classroom)
    expect(response.body).to include(student.name, "0097", second.name, "0006", "data:image/png;base64,")
    expect(response.body).not_to include(inactive.name)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(StudentManagementEvent.where(actor: admin).pluck(:event_type)).to include("login_info_viewed", "qr_downloaded", "login_information_downloaded", "login_cards_viewed")
  end
end
