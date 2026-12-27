require "rails_helper"

RSpec.describe ClassroomPolicy do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-policy-teacher@example.com", password: "password123!", teacher: true) }
  let(:other) { User.create!(name: "Other teacher", email: "classroom-policy-other@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-policy-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading", description: "Read together", lifecycle_status: :active, approved_at: Time.current)
  end

  it "limits the teacher scope and keeps the admin inventory separate" do
    classroom
    expect(described_class.new(teacher, classroom).show?).to be(true)
    expect(described_class.new(other, classroom).show?).to be(false)
    expect(described_class.new(admin, classroom).show?).to be(false)
    expect(described_class.new(teacher, classroom).manage_content?).to be(true)
    expect(described_class.new(other, classroom).manage_content?).to be(false)
    expect(described_class.new(admin, classroom).manage_content?).to be(false)
    expect(described_class.new(admin, classroom).admin_show?).to be(true)
    expect(described_class::Scope.new(teacher, Classroom.all).resolve).to contain_exactly(classroom)
    expect(described_class::Scope.new(other, Classroom.all).resolve).to be_empty
    expect(described_class::AdminScope.new(admin, Classroom.all).resolve).to include(classroom)
    expect(described_class::AdminScope.new(other, Classroom.all).resolve).to be_empty
  end

  it "allows student management by the registered active classroom teacher and global admin" do
    policy = described_class.new(teacher, classroom)
    expect(policy.view_students?).to be(true)
    expect(policy.manage_students?).to be(true)
    expect(described_class.new(other, classroom).view_students?).to be(false)
    expect(described_class.new(admin, classroom).manage_students?).to be(true)
    expect(described_class.new(admin, classroom).view_students?).to be(true)

    teacher.update!(teacher: false)
    expect(policy.view_students?).to be(false)
    expect(policy.manage_students?).to be(false)
  end

  it "rejects administrator assignment and disables a legacy teaching role" do
    expect(Classroom.new(teacher: admin, name: "New classroom")).not_to be_valid
    expect(classroom.update(teacher: admin)).to be(false)
    expect(classroom.reload.teacher).to eq(teacher)

    admin.update_column(:teacher, true)
    classroom.update_column(:teacher_id, admin.id)
    policy = described_class.new(admin, classroom)
    expect(policy).not_to be_create
    expect(policy).not_to be_show
    expect(policy).not_to be_close
    expect(policy).to be_manage_students
    expect(described_class::Scope.new(admin, Classroom.all).resolve).to be_empty
    expect(ClassroomFeedPolicy.new(admin, classroom)).not_to be_show
    expect(ClassroomFeedPolicy::Scope.new(admin, Classroom.all).resolve).to be_empty
  end

  it "blocks access to the roster of an operation-suspended or pending classroom" do
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    policy = described_class.new(teacher, classroom)
    expect(policy.view_students?).to be(false)
    expect(policy.manage_students?).to be(false)
    expect(policy.manage_content?).to be(false)
    admin_policy = described_class.new(admin, classroom)
    expect(admin_policy.view_students?).to be(true)
    expect(admin_policy.manage_students?).to be(false)

    pending = Classroom.create!(teacher:, name: "Pending", description: "Read together")
    expect(described_class.new(teacher, pending).view_students?).to be(false)
    expect(described_class.new(teacher, pending).manage_students?).to be(false)
    expect(described_class.new(admin, pending).view_students?).to be(false)
    expect(described_class.new(admin, pending).manage_students?).to be(false)
  end

  it "allows a suspended classroom's owner to view basic information and close it even after registration is removed" do
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Teacher registration removed")
    teacher.update!(teacher: false)
    policy = described_class.new(teacher, classroom)

    expect(policy.show?).to be(true)
    expect(policy.view_history?).to be(false)
    expect(policy.view_closed_settings?).to be(false)
    expect(policy.close?).to be(true)
    expect(policy.create?).to be(false)
    expect(described_class.new(admin, classroom).restore_operation?).to be(false)
    teacher.update!(suspended_at: Time.current)
    expect(policy.close?).to be(false)
    expect(policy.show?).to be(false)
  end

  it "allows only a current registered active teacher to read a closed classroom" do
    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    policy = described_class.new(teacher, classroom)
    expect(policy.show?).to be(true)
    expect(policy.manage?).to be(false)
    expect(policy.manage_content?).to be(false)
    expect(policy.view_closed_settings?).to be(true)
    expect(policy.close?).to be(false)
    expect(policy.view_students?).to be(true)
    expect(policy.manage_students?).to be(false)

    teacher.update!(teacher: false)
    expect(policy.show?).to be(false)
    expect(policy.view_students?).to be(false)
    expect(described_class::Scope.new(teacher, Classroom.all).resolve).to be_empty
    expect(described_class.new(admin, classroom).admin_show?).to be(true)
  end
end
