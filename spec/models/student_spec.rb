require "rails_helper"

RSpec.describe Student, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "student-model-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together") }

  def create_student(number:, active: true, classroom: self.classroom)
    described_class.create!(classroom:, name: "Student", student_number: number, avatar_key: Student::AVATAR_KEYS.first, active:)
  end

  it "requires a name, positive integer number and preset character" do
    student = described_class.new(classroom:, name: " ", student_number: 0, avatar_key: "unknown")
    expect(student).not_to be_valid
    expect(student.errors[:name]).to be_present
    expect(student.errors[:student_number]).to be_present
    expect(student.errors[:avatar_key]).to be_present

    student.assign_attributes(name: "Reader", student_number: "1.5", avatar_key: Student::AVATAR_KEYS.first)
    expect(student).not_to be_valid
    expect(student.errors[:student_number]).to be_present
    student.student_number = nil
    expect(student).not_to be_valid
    expect(student.errors[:student_number]).to be_present
  end

  it "automatically assigns a four-digit PIN and stores equal PINs using distinct ciphertext" do
    first = create_student(number: 1)
    second = create_student(number: 2)
    expect(first.student_pin).to match(/\A[0-9]{4}\z/)
    first.update!(student_pin: "0007")
    second.update!(student_pin: "0007")
    expect(first.reload.authenticates_pin?("0007")).to be(true)
    expect(first.authenticates_pin?("7")).to be(false)
    expect(first.ciphertext_for(:student_pin)).not_to eq("0007")
    expect(first.ciphertext_for(:student_pin)).not_to eq(second.reload.ciphertext_for(:student_pin))
    expect(first.update(student_pin: "12345")).to be(false)
    expect(first.reload.student_pin).to eq("0007")
    version = first.session_version
    first.update!(name: "Renamed")
    expect(first.reload).to have_attributes(student_pin: "0007", session_version: version)
  end

  it "allows number reuse from an inactive student but prohibits duplicate active numbers in one classroom" do
    original = create_student(number: 7)
    duplicate = described_class.new(classroom:, name: "Duplicate", student_number: 7, avatar_key: Student::AVATAR_KEYS.first)
    expect(duplicate).not_to be_valid
    expect(duplicate.errors[:student_number]).to be_present

    original.update!(active: false)
    replacement = create_student(number: 7)
    expect(original.reload.student_number).to eq(7)
    expect(replacement).to be_active
    expect(original.update(active: true)).to be(false)
    expect(original.reload).to be_inactive

    other = Classroom.create!(teacher:, name: "Other", application_purpose: "Read together")
    expect(create_student(number: 7, classroom: other)).to be_persisted
  end

  it "keeps the student's classroom immutable and collects only the required profile information" do
    student = create_student(number: 1)
    other = Classroom.create!(teacher:, name: "Other", application_purpose: "Read together")
    expect(student.update(classroom: other)).to be(false)
    expect(student.reload.classroom).to eq(classroom)
    expect(described_class.column_names & %w[user_id email gender phone student_pin_digest]).to be_empty
    expect(described_class::AVATAR_KEYS.size).to eq(32)
    expect(student).to be_active
  end
end
