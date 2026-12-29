require "rails_helper"

RSpec.describe StudentLibraryPolicy, type: :policy do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:replacement) { create_user("Replacement", teacher: true) }
  let(:classroom) { create_classroom(teacher) }
  let(:other_classroom) { create_classroom(replacement) }
  let(:student) { create_student(classroom, 1) }
  let(:peer) { create_student(classroom, 2) }

  def create_user(name, **attributes)
    User.create!(name:, email: "student-library-policy-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher)
    Classroom.create!(teacher:, name: "Reading", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  def create_student(classroom, number)
    classroom.students.create!(name: "Reader #{number}", student_number: number, avatar_key: Student::AVATAR_KEYS.first)
  end

  def readable(actor)
    described_class::Scope.new(actor, classroom.students).resolve
  end

  it "authorizes same-class readers and reserves every library change for the active owner" do
    outsider = create_student(other_classroom, 1)
    regular = create_user("Reader")
    admin = create_user("Admin", global_admin: true)
    expect(described_class.new(student, student).manage?).to be(true)

    [ student, peer, teacher ].each do |actor|
      expect(described_class.new(actor, student).show?).to be(true)
      expect(readable(actor)).to contain_exactly(student, peer)
    end
    [ peer, teacher, outsider, replacement, regular, admin, nil ].each do |actor|
      expect(described_class.new(actor, student).manage?).to be(false)
    end
    [ outsider, replacement, regular, nil ].each do |actor|
      expect(described_class.new(actor, student).show?).to be(false)
      expect(readable(actor)).to be_empty
    end
  end

  it "preserves teacher reads for an inactive student while restricting students" do
    peer
    student.update!(active: false)

    expect(described_class.new(teacher, student).show?).to be(true)
    expect(described_class.new(teacher, student).manage?).to be(false)
    expect(readable(teacher)).to contain_exactly(student, peer)
    expect(described_class.new(peer, student).show?).to be(false)
    expect(readable(peer)).to contain_exactly(peer)
    expect(described_class.new(student, student).manage?).to be(false)
    expect(readable(student)).to be_empty
  end

  it "blocks participants in a suspended classroom and allows qualified teacher reads after closure" do
    student
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    [ student, teacher ].each do |actor|
      expect(described_class.new(actor, student.reload).show?).to be(false)
      expect(described_class.new(actor, student).manage?).to be(false)
      expect(readable(actor)).to be_empty
    end

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Term ended")
    expect(described_class.new(teacher, student.reload).show?).to be(true)
    expect(described_class.new(teacher, student).manage?).to be(false)
    expect(readable(teacher)).to contain_exactly(student)
    expect(described_class.new(student, student).show?).to be(false)
    expect(described_class.new(student, student).manage?).to be(false)
    expect(readable(student)).to be_empty

    teacher.update!(teacher: false)
    expect(described_class.new(teacher, student).show?).to be(false)
    expect(readable(teacher)).to be_empty
  end

  it "gives administrators read-only access to active and inactive students across classroom operations" do
    admin = create_user("Admin", global_admin: true)
    peer.update!(active: false)

    %i[active suspended inactive].each do |status|
      classroom.suspend_operation!(actor: admin, reason: "Review") if status == :suspended
      classroom.close_operation!(actor: teacher, reason: "Term over") if status == :inactive

      [ student, peer ].each do |reader|
        policy = described_class.new(admin, reader.reload)
        expect(policy.show?).to be(true)
        expect(policy.manage?).to be(false)
      end
      expect(readable(admin)).to contain_exactly(student, peer)
    end
  end

  it "excludes classrooms outside the administrator investigation scope" do
    admin = create_user("Admin", global_admin: true)
    student

    %i[pending_approval rejected cancelled].each do |status|
      classroom.update_column(:lifecycle_status, status)
      expect(described_class.new(admin, student.reload).show?).to be(false)
      expect(readable(admin)).to be_empty
    end
  end

  it "checks the current assignment for both direct reads and the shelf owner scope" do
    expect(described_class.new(teacher, student).show?).to be(true)
    classroom.update_column(:teacher_id, replacement.id)

    expect(described_class.new(teacher, student.reload).show?).to be(false)
    expect(readable(teacher)).to be_empty
    expect(described_class.new(replacement, student).show?).to be(true)
    expect(readable(replacement)).to contain_exactly(student)
    expect(described_class.new(replacement, student).manage?).to be(false)
    expect(described_class.new(student, student).manage?).to be(true)
  end
end
