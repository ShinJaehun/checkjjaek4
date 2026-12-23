require "rails_helper"

RSpec.describe Classrooms::UpdateStudent do
  let(:teacher) { User.create!(name: "Teacher", email: "student-update-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def register(names)
    Classrooms::RegisterStudents.new(classroom, actor: teacher, names:).call!
  end

  it "preserves the student's identity, name, number and character on deactivation and requires a new number on collision" do
    original = register([ "Reader" ]).sole
    avatar = original.avatar_key
    operation = described_class.new(original, actor: teacher)
    operation.deactivate!
    expect(original.reload).to have_attributes(active: false, name: "Reader", student_number: 1, avatar_key: avatar, classroom:)
    replacement = register([ "New reader" ]).sole
    expect(replacement.student_number).to eq(1)

    expect { operation.reactivate! }.to raise_error(ActiveRecord::RecordInvalid)
    expect(original.reload).to have_attributes(active: false, student_number: 1, avatar_key: avatar)
    operation.reactivate!(student_number: 2)
    expect(original.reload).to have_attributes(active: true, student_number: 2, avatar_key: avatar, classroom:)
    expect(replacement.reload.student_number).to eq(1)

    operation.reactivate!(student_number: 3)
    expect(original.reload.student_number).to eq(2)
  end

  it "permits manual name and number edits but rejects an active number collision" do
    first, second = register([ "First", "Second" ])
    operation = described_class.new(second, actor: teacher)
    expect {
      operation.call!(name: "Renamed", student_number: first.student_number)
    }.to raise_error(ActiveRecord::RecordInvalid)
    expect(second.reload).to have_attributes(name: "Second", student_number: 2)

    operation.call!(name: "Renamed", student_number: 8, avatar_key: "invalid")
    expect(second.reload).to have_attributes(name: "Renamed", student_number: 8)
    expect(Student::AVATAR_KEYS).to include(second.avatar_key)
  end

  it "rechecks the active limit when reactivating a student" do
    original = register([ "Inactive" ]).sole
    operation = described_class.new(original, actor: teacher)
    operation.deactivate!
    register(Array.new(40) { |index| "Reader #{index}" })
    expect { operation.reactivate!(student_number: 41) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(original.reload).to be_inactive
    expect(classroom.active_students_count).to eq(40)
  end

  it "rejects changes after the classroom closes even if the request prepared the student earlier" do
    student = register([ "Reader" ]).sole
    operation = described_class.new(student, actor: teacher)
    Classroom.find(classroom.id).update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    expect { operation.call!(name: "Blocked", student_number: 2) }.to raise_error(Pundit::NotAuthorizedError)
    expect(student.reload).to have_attributes(name: "Reader", student_number: 1, active: true)
    expect { operation.deactivate! }.to raise_error(Pundit::NotAuthorizedError)
    expect(student.reload).to be_active
  end
end
