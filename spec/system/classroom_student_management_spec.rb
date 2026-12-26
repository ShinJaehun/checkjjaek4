require "rails_helper"

RSpec.describe "Classroom student management", type: :system do
  include Warden::Test::Helpers

  let(:teacher) { User.create!(name: "Teacher", email: "student-system-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  after { Warden.test_reset! }

  it "opens only one inline editor, switches from inactive, and focuses and clears the add row" do
    first, second = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: %w[First Second]).call!
    Classrooms::UpdateStudent.new(second, actor: teacher).deactivate!
    login_as teacher, scope: :user
    visit classroom_students_path(classroom, status: "inactive")

    click_link "학생 추가"
    expect(page).to have_link("활성 (1)", href: classroom_students_path(classroom, status: "active"))
    expect(page).to have_css("#new_student_row input[name='student[name]']:focus")
    expect(page).to have_no_css("#student_#{second.id}")
    within("#student_#{first.id}") { click_link "수정" }
    expect(page).to have_no_css("#new_student_row")

    click_link "학생 추가"
    within("#new_student_row") do
      expect(find_field("출석번호").value).to eq("2")
      fill_in "학생 이름", with: "Discarded"
      click_link "취소"
    end
    expect(page).to have_no_css("#new_student_row")
    expect(classroom.students.find_by(name: "Discarded")).to be_nil
  end

  it "reveals a PIN on request, clears it on close, and changes it from the same roster" do
    student = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Reader" ], student_pin: "0097").call!.sole
    login_as teacher, scope: :user
    visit classroom_students_path(classroom)
    expect(page).to have_no_text("0097")

    within("#student_#{student.id}") { click_button "PIN 조회" }
    within("#classroom_student_pin_modal[open]") do
      expect(page).to have_text("0097")
      click_link "닫기"
    end
    expect(page).to have_no_css("#classroom_student_pin_title", visible: :all)

    within("#student_#{student.id}") { click_link "PIN 변경" }
    within("#classroom_student_pin_modal[open]") do
      fill_in "새 PIN (숫자 4자리)", with: "0238"
      click_link "취소"
    end
    expect(page).to have_no_css("#classroom_student_pin_modal input[type='password']", visible: :all)
    expect(student.reload.student_pin).to eq("0097")

    within("#student_#{student.id}") { click_link "PIN 변경" }
    within("#classroom_student_pin_modal[open]") do
      fill_in "새 PIN (숫자 4자리)", with: "0238"
      click_button "저장"
    end
    expect(page).to have_text("PIN을 변경했습니다.")
    expect(page).to have_no_css("#classroom_student_pin_modal[open]")
    expect(student.reload.student_pin).to eq("0238")
    expect(page).to have_current_path(classroom_students_path(classroom))
  end

  it "edits a student inline and saves roster moves and deactivation together" do
    driven_by :selenium, using: :headless_chrome
    first, second, third = Classrooms::RegisterStudents.new(classroom, actor: teacher, names: %w[First Second Third]).call!
    login_as teacher, scope: :user
    visit classroom_students_path(classroom)

    within("#student_#{first.id}") do
      click_link "수정"
      fill_in "학생 이름", with: "Discarded"
      click_link "취소"
      expect(page).to have_content("First")
      click_link "수정"
      fill_in "학생 이름", with: "Edited"
      click_button "저장"
      expect(page).to have_content("Edited")
    end
    expect(page).to have_current_path(classroom_students_path(classroom, status: "active"))

    click_link "학생 정보 편집"
    within("[data-student-id='#{second.id}']") { click_button "위로 이동", enable_aria_label: true }
    within("[data-student-id='#{third.id}']") { click_button "비활성화" }
    expect(third.reload).to be_active
    click_button "전체 저장"
    expect(page).to have_content("학생 정보를 수정했습니다.")
    expect(classroom.students.active.in_roster_order.pluck(:id, :student_number)).to eq([ [ second.id, 1 ], [ first.id, 2 ] ])
    expect(third.reload).to be_inactive
  end

  it "registers students in bulk and restores an inactive student with a new number" do
    driven_by :selenium, using: :headless_chrome
    login_as teacher, scope: :user

    visit classroom_path(classroom)
    click_link "교실 관리"
    click_link "학생 관리"
    click_link "여러 명 추가"
    fill_in "추가할 학생 수", with: 1
    click_button "입력칸 만들기"
    click_button "제외"
    expect(page).to have_button("학생 등록", disabled: true)
    click_link "학생 수 변경"
    fill_in "추가할 학생 수", with: 3
    click_button "입력칸 만들기"
    fill_in "bulk_student_name_0", with: "Second reader"
    fill_in "bulk_student_name_1", with: "Excluded reader"
    fill_in "bulk_student_name_2", with: "First reader"
    rows = all("[data-student-registration-row]")
    within(rows.first) { expect(page).to have_button("위로 이동", disabled: true, enable_aria_label: true) }
    within(rows.last) { expect(page).to have_button("아래로 이동", disabled: true, enable_aria_label: true) }
    within(rows.last) { click_button "위로 이동", enable_aria_label: true }
    within(rows.first) { click_button "아래로 이동", enable_aria_label: true }
    within(all("[data-student-registration-row]").last) { click_button "제외" }
    expect(page).to have_css("[data-student-registration-row]", count: 2)
    expect(page).to have_field("bulk_student_name_0", with: "First reader")
    expect(page).to have_field("bulk_student_name_1", with: "Second reader")
    expect(all("[data-student-registration-row]").last).to have_text("2번")
    click_button "학생 등록"
    expect(page).to have_content("학생 2명을 등록했습니다.")
    second = classroom.students.find_by!(name: "Second reader")
    within("#student_#{second.id}") do
      accept_confirm { click_button "비활성화" }
    end
    expect(page).to have_no_css("#student_#{second.id}")

    click_link "학생 추가"
    within("#new_student_row") do
      fill_in "학생 이름", with: "Replacement reader"
      click_button "저장"
    end
    expect(page).to have_content("Replacement reader")
    expect(classroom.students.find_by!(name: "Replacement reader").student_number).to eq(2)

    click_link "비활성 (1)"
    within("#student_#{second.id}") { click_link "활성화" }
    expect(page).to have_content("기존 출석번호 2번은 다른 활성 학생이 사용 중입니다.")
    expect(find_field("출석번호").value).to eq("3")
    click_button "활성화"
    expect(page).to have_content("학생을 활성화했습니다.")
    expect(second.reload).to have_attributes(active: true, student_number: 3)
  end
end
