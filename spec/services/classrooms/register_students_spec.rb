require "rails_helper"

RSpec.describe Classrooms::RegisterStudents do
  let(:teacher) { User.create!(name: "Teacher", email: "student-registration-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def register(names, actor: teacher)
    described_class.new(classroom, actor:, names:).call!
  end

  it "assigns consecutive active numbers and minimizes character duplication through the 40-student limit" do
    students = register(Array.new(40) { |index| "Reader #{index}" })
    expect(students.map(&:student_number)).to eq((1..40).to_a)
    expect(students.first(32).map(&:avatar_key).uniq.size).to eq(32)
    expect(students.map(&:avatar_key).uniq.size).to eq(32)
    expect(students.group_by(&:avatar_key).values.map(&:size).max).to eq(2)
    expect(classroom.active_students_count).to eq(40)
    expect(StudentBookshelf.where(student_id: students.map(&:id), is_default: true).count).to eq(40)
    expect { register([ "Over limit" ]) }.to raise_error(described_class::InvalidCount)
    expect(classroom.students.count).to eq(40)

    last = students.last
    Classrooms::UpdateStudent.new(last, actor: teacher).deactivate!
    replacement = register([ "Replacement" ]).sole
    expect(replacement.student_number).to eq(40)
    expect(replacement.default_bookshelf).to have_attributes(name: "내 책장", position: 0, is_default: true)
    expect(last.reload).to be_inactive
    expect(classroom.active_students_count).to eq(40)
  end

  it "assigns from the maximum active number without moving existing students" do
    first, second, third = register([ "First", "Second", "Third" ])
    Classrooms::UpdateStudent.new(second, actor: teacher).deactivate!
    Classrooms::UpdateStudent.new(third, actor: teacher).call!(name: third.name, student_number: 12)

    fourth, fifth = register([ "Fourth", "Fifth" ])
    expect([ fourth.student_number, fifth.student_number ]).to eq([ 13, 14 ])
    expect(first.reload.student_number).to eq(1)
    expect(second.reload.student_number).to eq(2)
  end

  it "rolls back every student if any submitted name is invalid" do
    expect {
      expect {
        register([ "Valid reader", " ", "Another reader" ])
      }.to raise_error(ActiveRecord::RecordInvalid)
    }.not_to change(StudentBookshelf, :count)
    expect(classroom.students.reload).to be_empty
    expect(classroom.next_student_number).to eq(1)
  end

  it "rejects a batch larger than the remaining number of places without partial registration" do
    register(Array.new(39) { |index| "Reader #{index}" })
    expect { register([ "One", "Two" ]) }.to raise_error(described_class::InvalidCount)
    expect(classroom.students.count).to eq(39)
  end

  it "rechecks the teacher and classroom under lock before registering any students" do
    registration = described_class.new(classroom, actor: teacher, names: [ "Blocked" ])
    Classroom.find(classroom.id).update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")

    expect { registration.call! }.to raise_error(Pundit::NotAuthorizedError)
    expect(classroom.students).to be_empty

    Classroom.find(classroom.id).update!(operation_suspended_at: nil, operation_suspension_reason: nil)
    User.find(teacher.id).update!(teacher: false)
    expect { registration.call! }.to raise_error(Pundit::NotAuthorizedError)
    expect(classroom.students).to be_empty
  end

  it "does not grant another teacher registration access to the classroom" do
    other = User.create!(name: "Other", email: "student-registration-other@example.com", password: "password123!", teacher: true)
    expect { register([ "Blocked" ], actor: other) }.to raise_error(Pundit::NotAuthorizedError)
    expect(classroom.students).to be_empty
  end
end
