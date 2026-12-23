require "rails_helper"

RSpec.describe "Concurrent student authentication limits" do
  self.use_transactional_tests = false

  before do
    @teacher = User.create!(name: "Teacher", email: "pin-concurrent-#{SecureRandom.hex(6)}@example.com", password: "password123!", teacher: true)
    @classroom = Classroom.create!(teacher: @teacher, name: "Reading", application_purpose: "Read", lifecycle_status: :active, approved_at: Time.current)
    @student = Classrooms::RegisterStudents.new(@classroom, actor: @teacher, names: [ "Reader" ]).call!.sole
  end

  after do
    StudentLoginAttempt.where(classroom: @classroom).delete_all
    StudentManagementEvent.where(classroom: @classroom).delete_all
    Student.where(classroom: @classroom).delete_all
    @classroom.destroy!
    @teacher.destroy!
  end

  it "serializes simultaneous failures with a PIN change and its counter reset" do
    classroom_id = @classroom.id
    student_id = @student.id
    teacher_id = @teacher.id
    4.times do
      @classroom.with_lock do
        StudentPinAttemptLimiter.new(classroom: @classroom, student: @student, remote_ip: "203.0.113.10").record_failure!
      end
    end
    ready = Queue.new
    start = Queue.new
    operations = [
      -> {
        classroom = Classroom.find(classroom_id)
        classroom.with_lock do
          limiter = StudentPinAttemptLimiter.new(classroom:, student: Student.find(student_id), remote_ip: "203.0.113.10")
          limiter.record_failure! unless limiter.blocked?
        end
      },
      -> { Classrooms::ManageStudentCredentials.new(Classroom.find(classroom_id), actor: User.find(teacher_id)).change_pin!(student_id, pin: "0042") }
    ]
    threads = operations.map do |operation|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          operation.call
        end
      end
    end
    threads.size.times { ready.pop }
    threads.size.times { start << true }
    threads.each(&:value)
    expect(@student.reload.student_pin).to eq("0042")
    expect(StudentLoginAttempt.where(student: @student).currently_blocked).to be_empty
    expect(StudentLoginAttempt.where(student: @student).pluck(:failure_count)).to all(be <= 1)
    expect(StudentLoginAttempt.where(classroom: @classroom, student: nil).sole.failure_count).to eq(5)
  end
end
