require "rails_helper"

RSpec.describe StudentPinAttemptLimiter do
  let(:teacher) { User.create!(name: "Teacher", email: "pin-attempt-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let!(:students) { Classrooms::RegisterStudents.new(classroom, actor: teacher, names: [ "One", "Two" ]).call! }
  let(:student) { students.first }
  let(:other) { students.last }
  let(:credentials) { Classrooms::ManageStudentCredentials.new(classroom, actor: teacher) }

  def limiter(student:, ip: "203.0.113.10")
    described_class.new(classroom:, student:, remote_ip: ip)
  end

  def fail_attempt(student:, ip: "203.0.113.10")
    classroom.with_lock do
      attempt_limiter = limiter(student:, ip:)
      attempt_limiter.blocked? || attempt_limiter.record_failure!
    end
  end

  it "isolates students sharing an IP and blocks distributed guessing after fifteen failures" do
    3.times do |index|
      5.times { fail_attempt(student:, ip: "203.0.113.#{index + 1}") }
    end
    expect(limiter(student:, ip: "203.0.113.20")).to be_blocked
    expect(limiter(student: other, ip: "203.0.113.1")).not_to be_blocked
    expect(StudentLoginAttempt.where(student:).currently_blocked.count).to eq(4)
    expect(StudentLoginAttempt.pluck(:scope_key).join).not_to include("203.0.113")
  end

  it "keeps the aggregate classroom IP restriction when student counters are reset or unlocked" do
    5.times { fail_attempt(student:) }
    195.times { fail_attempt(student: nil) }
    expect(limiter(student: other)).to be_blocked
    credentials.unlock!(student.id)
    expect(StudentLoginAttempt.where(student:)).to be_empty
    expect(limiter(student:)).to be_blocked
    credentials.reset_pin!(other.id)
    expect(limiter(student: other)).to be_blocked
    expect(limiter(student: other, ip: "203.0.113.11")).not_to be_blocked
  end

  it "retains failed attempts on PIN reads and QR regeneration and clears them on PIN replacement" do
    5.times { fail_attempt(student:) }
    credentials.read_pin!(student.id)
    credentials.regenerate_token!
    expect(limiter(student:)).to be_blocked
    version = student.reload.session_version
    credentials.change_pin!(student.id, pin: student.student_pin)
    expect(student.reload.session_version).to eq(version + 1)
    expect(limiter(student:)).not_to be_blocked
    expect(StudentLoginAttempt.where(student:)).to be_empty
    expect(StudentLoginAttempt.where(classroom:, student: nil).sole.failure_count).to eq(5)
  end

  it "rolls back a PIN change, version bump and failed-attempt reset if its audit fails" do
    5.times { fail_attempt(student:) }
    pin = student.reload.student_pin
    version = student.session_version
    allow(StudentManagementEvent).to receive(:record!).and_raise(ActiveRecord::RecordInvalid.new(StudentManagementEvent.new))
    expect { credentials.change_pin!(student.id, pin: pin == "1234" ? "4321" : "1234") }.to raise_error(ActiveRecord::RecordInvalid)
    expect(student.reload).to have_attributes(student_pin: pin, session_version: version)
    expect(limiter(student:)).to be_blocked
  end
end
