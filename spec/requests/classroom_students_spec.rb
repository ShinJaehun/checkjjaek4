require "rails_helper"

RSpec.describe "Classroom student registration and management", type: :request do
  let(:teacher) { User.create!(name: "Teacher", email: "student-request-teacher@example.com", password: "password123!", teacher: true) }
  let(:other) { User.create!(name: "Other teacher", email: "student-request-other@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "student-request-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def register(names)
    Classrooms::RegisterStudents.new(classroom, actor: teacher, names:).call!
  end

  def roster_row(student, **changes)
    { student_number: student.student_number, name: student.name, deactivate: "0",
      updated_at: student.updated_at.iso8601(6) }.merge(changes)
  end

  it "shares the admin classroom identity while keeping credential tools and roster controls separate" do
    student = register([ "Reader" ]).sole
    sign_in teacher
    get classroom_students_path(classroom, context: "admin")
    expect(response).to have_http_status(:ok)
    teacher_page = Nokogiri::HTML(response.body)
    expect(teacher_page.at_css("#admin_classroom_identity, nav[aria-label='운영 관리']")).to be_nil
    expect(teacher_page.at_css("a[href='#{admin_classroom_path(classroom)}']")).to be_nil
    expect(teacher_page.text).to include(I18n.t("students.active_count", count: 1))
    expect(teacher_page.at_css("[data-field='student-tools'] form[action='#{login_info_classroom_student_credentials_path(classroom)}']")).to be_present

    sign_in admin
    get classroom_students_path(classroom, status: "all")
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("nav[aria-label='운영 관리'] a[href='#{admin_classrooms_path}'][aria-current='page']")).to be_present
    expect(page.at_css("a[data-back-link][href='#{admin_classrooms_path}']").text.strip).to eq("교실 관리로")
    identity = page.at_css("#admin_classroom_identity")
    expect(identity.at_css("h1").text).to eq(classroom.name)
    expect(identity.at_css("[data-icon='users-round']")).to be_present
    expect(identity.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    expect(identity.at_css("span[aria-hidden='true'][style]")["style"]).to include(classroom.brand_color_hex)
    teacher_profile = identity.at_css("a[href='#{user_path(teacher)}']")
    expect(identity.at_css("a[href='#{admin_user_path(teacher)}'] img")).to be_present
    expect(teacher_profile.text.strip).to eq(teacher.name)
    expect(identity.at_css("[data-active-student-count]").text.strip).to eq(I18n.t("classrooms.active_student_count", count: 1))
    expect(identity.css("[data-field='title-actions'] a").map { |link| [ link.text.strip, link["href"] ] }).to eq(
      [ [ "상세", admin_classroom_path(classroom) ] ]
    )
    expect(identity.at_css("[data-field='student-tools'], [data-field='account-status'], [data-field='teacher-qualification']")).to be_nil
    expect(page.text).not_to include(I18n.t("students.active_count", count: 1), "학생 관리 · #{classroom.name}")
    expect(page.css("[data-field='student-tools'] form").map { |form| form["action"] }).to eq(
      [ login_info_classroom_student_credentials_path(classroom), download_classroom_student_credentials_path(classroom),
        print_cards_classroom_student_credentials_path(classroom), reset_pins_classroom_student_credentials_path(classroom) ]
    )
    expect(page.css("nav[aria-label='학생 상태'] a").map { |link| link["href"] }).to eq(
      %w[active inactive all].map { |status| classroom_students_path(classroom, status:) }
    )
    expect(page.at_css("a[href='#{new_classroom_student_path(classroom, status: 'all')}']")).to be_present
    expect(page.at_css("#student_#{student.id} a[href='#{edit_classroom_student_path(classroom, student, status: 'all')}']")).to be_present
    expect(StudentManagementEvent.where(classroom:, actor: admin, event_type: "roster_viewed")).to exist
  end

  it "lists the roster and registers a student from the inline row using the default number" do
    sign_in teacher
    get classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{edit_classroom_path(classroom)}']")).to be_present
    get edit_classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{classroom_students_path(classroom)}']")).to be_present
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("학생 관리", "학생 추가", "여러 명 추가", "로그인 주소 및 QR", "활성 학생 수: 0명")
    get new_classroom_student_path(classroom, status: "inactive"), headers: { "Turbo-Frame" => "classroom_student_roster" }
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("nav[aria-label='학생 상태'] a[aria-current='page']").text).to eq("활성 (0)")
    row = page.at_css("turbo-frame#classroom_student_roster table #new_student_row")
    expect(row.at_css("input[name='student[student_number]']")["value"]).to eq("1")
    expect(row.at_css("input[name='student[name]']")).to be_present

    expect {
      post classroom_students_path(classroom), params: {
        student: { name: " Reader ", classroom_id: -1, avatar_key: "invalid", active: false, gender: "ignored" }
      }
    }.to change(Student, :count).by(1)
    student = classroom.students.sole
    expect(response).to redirect_to(classroom_students_path(classroom))
    expect(student).to have_attributes(classroom:, name: "Reader", student_number: 1, active: true)
    expect(Student::AVATAR_KEYS).to include(student.avatar_key)
    expect(request.filtered_parameters.dig("student", "name")).to eq("[FILTERED]")

    get classroom_students_path(classroom)
    row = Nokogiri::HTML(response.body).at_css("#student_#{student.id}")
    expect(row.text).to match(/1번\s+Reader\s+활성/)
    expect(row.at_css("img")["src"]).to include("#{student.avatar_key}_128")
  end

  it "retains inline inputs on a duplicate number and registers the corrected number" do
    existing = register([ "Existing" ]).sole
    sign_in teacher

    expect {
      post classroom_students_path(classroom), params: { student: { name: "Draft", student_number: existing.student_number } }
    }.not_to change(Student, :count)
    expect(response).to have_http_status(:unprocessable_content)
    row = Nokogiri::HTML(response.body).at_css("#new_student_row")
    expect(row.at_css("input[name='student[name]']")["value"]).to eq("Draft")
    expect(row.at_css("input[name='student[student_number]']")["value"]).to eq("1")
    expect(row.at_css("[role='alert']")).to be_present

    post classroom_students_path(classroom), params: { student: { name: "Draft", student_number: 7 } }
    expect(response).to redirect_to(classroom_students_path(classroom))
    expect(classroom.students.find_by!(name: "Draft")).to have_attributes(student_number: 7, active: true)
  end

  it "previews the next active numbers and preserves every name when a Turbo bulk registration fails" do
    register([ "Existing" ])
    sign_in teacher
    get new_classroom_bulk_student_registration_path(classroom), params: { count: 2 }
    page = Nokogiri::HTML(response.body)
    rows = page.css("[data-student-registration-row]")
    expect(rows.size).to eq(2)
    expect(rows.first.text).to include("2번")
    expect(rows.last.text).to include("3번")

    expect {
      post classroom_bulk_student_registrations_path(classroom), params: {
        bulk_student_registration: { names: [ "Valid reader", " " ] }
      }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change(Student, :count)
    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#bulk_student_name_0")["value"]).to eq("Valid reader")
    expect(page.css("[data-student-registration-row]").size).to eq(2)
    expect(page.text).to include("학생을 등록하지 못했습니다.")

    expect {
      post classroom_bulk_student_registrations_path(classroom), params: {
        bulk_student_registration: { names: [ "Second", "Third" ] }
      }
    }.to change(Student, :count).by(2)
    expect(response).to redirect_to(classroom_students_path(classroom))
    expect(classroom.students.active.in_roster_order.pluck(:student_number, :name)).to eq(
      [ [ 1, "Existing" ], [ 2, "Second" ], [ 3, "Third" ] ]
    )
  end

  it "supports manual edits, deactivation, number reuse and choosing a new number for reactivation" do
    first, second = register([ "First", "Second" ])
    avatar_key = second.avatar_key
    sign_in teacher

    patch classroom_student_path(classroom, second), params: { student: { name: "Edited", student_number: 1 } }
    expect(response).to have_http_status(:unprocessable_content)
    editor = Nokogiri::HTML(response.body).at_css("#student_#{second.id}")
    expect(editor.at_css("input[name='student[name]']")["value"]).to eq("Edited")
    expect(editor.at_css("input[name='student[student_number]']")["value"]).to eq("1")
    expect(editor.at_css("[role='alert']")).to be_present
    expect(second.reload).to have_attributes(name: "Second", student_number: 2)

    patch classroom_student_path(classroom, second), params: { student: { name: "Edited", student_number: 5 } }
    expect(second.reload).to have_attributes(name: "Edited", student_number: 5, avatar_key:)
    patch deactivate_classroom_student_path(classroom, second)
    expect(response).to redirect_to(classroom_students_path(classroom, status: "active"))
    expect(second.reload).to have_attributes(active: false, student_number: 5, avatar_key:)
    expect(Student.find(second.id)).to eq(second)

    patch classroom_student_path(classroom, first), params: { student: { name: "First", student_number: 5 } }
    expect(first.reload.student_number).to eq(5)
    get classroom_students_path(classroom, status: "all")
    page = Nokogiri::HTML(response.body)
    expect(page.css("tr[id^='student_']").map { |row| row["id"] }).to eq([ "student_#{first.id}", "student_#{second.id}" ])

    get reactivation_classroom_student_path(classroom, second, status: "inactive")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("다른 활성 학생이 사용 중입니다.")
    expect(Nokogiri::HTML(response.body).at_css("input[name='student[student_number]']")["value"]).to eq("6")
    patch reactivate_classroom_student_path(classroom, second), params: { student: { student_number: 5 } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(second.reload).to have_attributes(active: false, student_number: 5)

    patch reactivate_classroom_student_path(classroom, second, status: "inactive"), params: { student: { student_number: 6 } }
    expect(response).to redirect_to(classroom_students_path(classroom, status: "inactive"))
    expect(second.reload).to have_attributes(active: true, student_number: 6, name: "Edited", avatar_key:)

    expect { delete classroom_student_path(classroom, second) }.not_to change(Student, :count)
    expect(second.reload).to be_inactive
  end

  it "swaps occupied numbers, audits admin changes, and revokes an existing session on bulk deactivation" do
    first, second, third = register(%w[First Second Third])
    student_browser = ActionDispatch::Integration::Session.new(Rails.application)
    student_browser.post public_student_login_path(student_login_token: classroom.reload.student_login_token),
                         params: { student_id: third.id, student_pin: third.student_pin }
    expect(student_browser.response).to have_http_status(:see_other)
    expect(student_browser.response.location).to eq("#{student_browser.request.base_url}#{classroom_path(classroom)}")

    sign_in admin
    patch bulk_update_classroom_students_path(classroom), params: { students: {
      first.id => roster_row(first, student_number: 2),
      second.id => roster_row(second, student_number: 1, name: "Edited"),
      third.id => roster_row(third, deactivate: "1")
    } }
    expect(request.filtered_parameters["students"]).to eq("[FILTERED]")
    expect(response).to redirect_to(classroom_students_path(classroom, status: "active"))
    expect(classroom.students.active.in_roster_order.pluck(:id, :student_number, :name)).to eq(
      [ [ second.id, 1, "Edited" ], [ first.id, 2, "First" ] ]
    )
    expect(third.reload).to be_inactive
    expect(StudentManagementEvent.where(classroom:, actor: admin, student: third, event_type: "student_deactivated")).to exist
    expect(StudentManagementEvent.where(classroom:, actor: admin, student: second, event_type: "student_updated")).to exist

    # Re-enabling the account must not revive its pre-deactivation session.
    Classrooms::UpdateStudent.new(third, actor: admin).reactivate!
    student_browser.get classroom_path(classroom)
    expect(student_browser.response).to have_http_status(:see_other)
    login_path = public_student_login_path(student_login_token: classroom.student_login_token)
    expect(student_browser.response.location).to eq("#{student_browser.request.base_url}#{login_path}")
  end

  it "rolls back roster edits and preserves inputs when a name or final attendance number is invalid" do
    first, second, third = register(%w[First Second Third])
    version = third.session_version
    sign_in admin

    [ roster_row(second, name: " "), roster_row(second, student_number: 3) ].each do |invalid_row|
      expect {
        patch bulk_update_classroom_students_path(classroom), params: { students: {
          first.id => roster_row(first, student_number: 3, name: "Draft"),
          second.id => invalid_row, third.id => roster_row(third, deactivate: "1")
        } }
      }.not_to change(StudentManagementEvent, :count)
      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("input[name='students[#{first.id}][name]']")["value"]).to eq("Draft")
      expect(page.at_css("input[name='students[#{third.id}][deactivate]']")["value"]).to eq("1")
      expect(page.at_css("[role='alert']")).to be_present
      expect(first.reload).to have_attributes(name: "First", student_number: 1)
      expect(second.reload).to have_attributes(name: "Second", student_number: 2)
      expect(third.reload).to have_attributes(active: true, student_number: 3, session_version: version)
    end
  end

  it "rejects foreign or stale rows and denies bulk editing to another teacher" do
    student = register([ "Reader" ]).sole
    other_classroom = Classroom.create!(teacher: other, lifecycle_status: :active, approved_at: Time.current, name: "Other")
    other_student = Classrooms::RegisterStudents.new(other_classroom, actor: other, names: [ "Other reader" ]).call!.sole
    other_browser = ActionDispatch::Integration::Session.new(Rails.application)
    other_browser.post user_session_path, params: { user: { email: other.email, password: "password123!" } }
    other_browser.get bulk_edit_classroom_students_path(other_classroom)
    expect(other_browser.response).to have_http_status(:ok)
    other_browser.get bulk_edit_classroom_students_path(classroom)
    expect(other_browser.response).to have_http_status(:not_found)
    other_browser.patch bulk_update_classroom_students_path(classroom), params: { students: { student.id => roster_row(student, name: "Forbidden") } }
    expect(other_browser.response).to have_http_status(:not_found)
    expect(student.reload.name).to eq("Reader")

    sign_in teacher
    patch bulk_update_classroom_students_path(classroom), params: { students: { other_student.id => roster_row(other_student, name: "Foreign") } }
    expect(response).to redirect_to(bulk_edit_classroom_students_path(classroom, status: "active"))
    expect(other_student.reload.name).to eq("Other reader")

    stale = roster_row(student, name: "Stale draft")
    student.update!(name: "Newer edit", updated_at: 1.minute.from_now)
    patch bulk_update_classroom_students_path(classroom), params: { students: { student.id => stale } }
    expect(response).to redirect_to(bulk_edit_classroom_students_path(classroom, status: "active"))
    expect(student.reload.name).to eq("Newer edit")
  end

  it "hides registration at 40 active students and rejects a direct attempt to exceed the limit" do
    register(Array.new(40) { |index| "Reader #{index}" })
    sign_in teacher
    get classroom_students_path(classroom)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href^='#{new_classroom_student_path(classroom)}']")).to be_nil
    expect(page.at_css("a[href='#{new_classroom_bulk_student_registration_path(classroom)}']")).to be_nil
    expect {
      post classroom_students_path(classroom), params: { student: { name: "Over limit" } }
    }.not_to change(Student, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("최대 40명")
  end

  it "blocks another teacher and cross-classroom student IDs while allowing the admin roster" do
    student = register([ "Private reader" ]).sole
    other_classroom = Classroom.create!(teacher: other, lifecycle_status: :active, approved_at: Time.current, name: "Other", description: "Read")
    other_student = Classrooms::RegisterStudents.new(other_classroom, actor: other, names: [ "Other reader" ]).call!.sole

    sign_in teacher
    get edit_classroom_student_path(classroom, other_student)
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    patch classroom_student_path(classroom, other_student), params: { student: { name: "Blocked", student_number: 9 } }
    expect(response).to have_http_status(:not_found)
    expect(other_student.reload.name).to eq("Other reader")

    sign_in other
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in other
    expect {
      post classroom_students_path(classroom), params: { student: { name: "Blocked" } }
    }.not_to change(Student, :count)
    sign_in admin
    get admin_classroom_path(classroom)
    expect(response.body).to include(classroom_students_path(classroom))
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(student.name)
    expect(StudentManagementEvent.where(classroom:, actor: admin, event_type: "roster_viewed")).to exist
    patch classroom_student_path(classroom, other_student), params: { student: { name: "Blocked", student_number: 9 } }
    expect(response).to have_http_status(:not_found)
    expect(other_student.reload.name).to eq("Other reader")
    expect(student.reload).to be_active
  end

  it "blocks roster access during operation suspension and allows only read-only access after closure" do
    student = register([ "Reader" ]).sole
    sign_in teacher
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    get classroom_students_path(classroom)
    expect(response).to redirect_to(root_path)
    expect {
      post classroom_students_path(classroom), params: { student: { name: "Blocked" } }
    }.not_to change(Student, :count)
    expect(response).to redirect_to(root_path)

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Read together")
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#student_#{student.id}").text).to include(student.name)
    expect(page.at_css("a[href^='#{new_classroom_student_path(classroom)}']")).to be_nil
    expect(page.at_css("a[href^='#{edit_classroom_student_path(classroom, student)}']")).to be_nil
    get bulk_edit_classroom_students_path(classroom)
    expect(response).to redirect_to(root_path)
    patch bulk_update_classroom_students_path(classroom), params: { students: { student.id => roster_row(student, deactivate: "1") } }
    expect(response).to redirect_to(root_path)
    patch deactivate_classroom_student_path(classroom, student)
    expect(response).to redirect_to(root_path)
    expect(student.reload).to be_active

    teacher.update!(teacher: false)
    get classroom_students_path(classroom)
    expect(response).to have_http_status(:not_found)
  end
end
