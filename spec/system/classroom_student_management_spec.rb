require "rails_helper"

RSpec.describe "Classroom student management", type: :system do
  include Warden::Test::Helpers

  let(:teacher) { User.create!(name: "Teacher", email: "student-system-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  after { Warden.test_reset! }

  it "registers students in bulk and restores an inactive student with a new number" do
    driven_by :selenium, using: :headless_chrome
    login_as teacher, scope: :user

    visit classroom_path(classroom)
    click_link "교실 관리"
    click_link "학생 관리"
    click_link "여러 명 추가"
    fill_in "추가할 학생 수", with: 2
    click_button "입력칸 만들기"
    expect(page).to have_css("[data-student-registration-row]", count: 2)
    fill_in "bulk_student_name_0", with: "First reader"
    fill_in "bulk_student_name_1", with: "Second reader"
    click_button "학생 등록"
    expect(page).to have_content("학생 2명을 등록했습니다.")
    second = classroom.students.find_by!(name: "Second reader")
    within("#student_#{second.id}") do
      accept_confirm { click_button "비활성화" }
    end
    expect(page).to have_no_css("#student_#{second.id}")

    click_link "학생 추가"
    fill_in "학생 이름", with: "Replacement reader"
    click_button "학생 추가"
    expect(page).to have_content("Replacement reader")
    expect(classroom.students.find_by!(name: "Replacement reader").student_number).to eq(2)

    click_link "비활성 (1)"
    within("#student_#{second.id}") { click_link "재활성화" }
    expect(page).to have_content("기존 출석번호 2번은 다른 활성 학생이 사용 중입니다.")
    expect(find_field("출석번호").value).to eq("3")
    click_button "재활성화"
    expect(page).to have_content("학생을 재활성화했습니다.")
    expect(second.reload).to have_attributes(active: true, student_number: 3)
  end
end
