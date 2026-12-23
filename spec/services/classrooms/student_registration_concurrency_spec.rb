require "rails_helper"

RSpec.describe "Concurrent student registrations" do
  self.use_transactional_tests = false

  before do
    suffix = SecureRandom.hex(6)
    @teacher = User.create!(name: "Teacher", email: "student-concurrent-#{suffix}@example.com", password: "password123!", teacher: true)
    @classroom = Classroom.create!(teacher: @teacher, name: "Reading", application_purpose: "Read together",
                                  lifecycle_status: :active, approved_at: Time.current)
  end

  after do
    Student.where(classroom_id: @classroom.id).delete_all
    @classroom.destroy!
    @teacher.destroy!
  end

  def concurrent_registrations
    teacher_id = @teacher.id
    classroom_id = @classroom.id
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          actor = User.find(teacher_id)
          classroom = Classroom.find(classroom_id)
          ready << true
          start.pop
          Classrooms::RegisterStudents.new(classroom, actor:, names: [ "Candidate #{index}" ]).call!
          :registered
        rescue Classrooms::RegisterStudents::InvalidCount
          :rejected
        end
      end
    end
    threads.size.times { ready.pop }
    threads.size.times { start << true }
    threads.map(&:value)
  end

  it "allocates distinct active student numbers to simultaneous registrations" do
    expect(concurrent_registrations).to contain_exactly(:registered, :registered)
    expect(@classroom.students.active.in_roster_order.pluck(:student_number)).to eq([ 1, 2 ])
    expect(@classroom.students.active.distinct.count(:avatar_key)).to eq(2)
  end

  it "allows only one registration for the last active student place" do
    Classrooms::RegisterStudents.new(@classroom, actor: @teacher, names: Array.new(39) { |index| "Reader #{index}" }).call!
    expect(concurrent_registrations).to contain_exactly(:registered, :rejected)
    expect(@classroom.students.active.count).to eq(40)
    expect(@classroom.students.active.in_roster_order.pluck(:student_number)).to eq((1..40).to_a)
  end
end
