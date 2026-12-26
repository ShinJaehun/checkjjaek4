require "rails_helper"
require "tmpdir"

RSpec.describe "Student authentication with browser CSRF protection", type: :system do
  include Warden::Test::Helpers

  let(:teacher) { User.create!(name: "Teacher", email: "student-csrf-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading classroom", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end
  let!(:student) do
    Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "Reader" ], student_pin: "0074").call!.sole
  end

  around do |example|
    previous_protection = ApplicationController.allow_forgery_protection
    previous_origin_check = ApplicationController.forgery_protection_origin_check
    ApplicationController.allow_forgery_protection = true
    ApplicationController.forgery_protection_origin_check = true
    example.run
  ensure
    ApplicationController.allow_forgery_protection = previous_protection
    ApplicationController.forgery_protection_origin_check = previous_origin_check
  end

  after { Warden.test_reset! }

  it "submits the student login form with its same origin and without the token in the Referer" do
    driven_by :selenium, using: :headless_chrome
    login_path = public_student_login_path(student_login_token: classroom.student_login_token)
    visit login_path

    login_headers = Queue.new
    subscriber = ->(_name, _start, _finish, _id, payload) do
      if payload[:controller] == "StudentSessionsController" && payload[:action] == "create"
        request = payload.fetch(:request)
        login_headers << [ request.origin, request.referer, request.base_url ]
      end
    end

    ActiveSupport::Notifications.subscribed(subscriber, "start_processing.action_controller") do
      find("label", text: "1번", exact_text: true).click
      fill_in "PIN", with: "0074"
      click_button "로그인"
      expect(page).to have_current_path(classroom_path(classroom))
      within("[data-classroom-student-avatars]") do
        find("a[href='#{classroom_student_profile_path(classroom, student)}']").click
      end
      expect(page).to have_current_path(classroom_student_profile_path(classroom, student))
      expect(page).to have_content(student.name)
    end

    expect(login_headers.size).to eq(1)
    origin, referer, base_url = login_headers.pop
    expect(origin).to eq(base_url)
    expect(referer).to eq("#{base_url}/")

    menu = "button[data-action='mobile-navigation#toggle']"
    find(menu).click if page.has_css?(menu, wait: 0)
    click_button "로그아웃"
    expect(page).to have_current_path(login_path)
  end

  it "reveals a PIN in the roster modal and downloads Excel after returning from the QR page with Turbo" do
    Dir.mktmpdir("student-csrf-downloads") do |directory|
      driven_by :selenium, using: :headless_chrome do |options|
        options.add_preference("download.default_directory", directory)
        options.add_preference("download.prompt_for_download", false)
      end
      login_as teacher, scope: :user
      roster_path = classroom_students_path(classroom)
      visit roster_path
      click_button "로그인 주소 및 QR"
      expect(page).to have_content("교실 로그인 URL")
      active_roster_path = classroom_students_path(classroom, status: "active")
      find("a[data-back-link][href='#{active_roster_path}']").click
      expect(page).to have_current_path(active_roster_path)

      expect(page).to have_no_text(:all, "0074")
      within("#student_#{student.id}") { click_button "PIN 조회" }
      within("#classroom_student_pin_modal[open]") do
        expect(page).to have_text("0074")
        click_link "닫기"
      end
      expect(page).to have_no_css("#classroom_student_pin_modal[open]", visible: :all)
      expect(page).to have_no_css("#classroom_student_pin_title", visible: :all)
      expect(page).to have_no_text(:all, "0074")
      expect(page).to have_current_path(active_roster_path)

      click_button "로그인 정보 Excel 다운로드"
      file = File.join(directory, "classroom-logins-#{classroom.id}.xlsx")
      signature = page.document.synchronize(10, errors: [ Errno::ENOENT ]) { File.binread(file, 4) }
      expect(signature).to eq("PK\x03\x04".b)
      expect(StudentManagementEvent.where(classroom:, actor: teacher, event_type: "login_information_downloaded")).to exist
    end
  end
end
