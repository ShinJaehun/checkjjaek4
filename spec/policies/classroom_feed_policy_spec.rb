require "rails_helper"

RSpec.describe ClassroomFeedPolicy, type: :policy do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-policy-owner@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-policy-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Classroom", application_purpose: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let(:student) { classroom.students.create!(name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:post) { classroom.classroom_jjaeks.create!(student:, content: "A post") }

  it "restricts feed scopes to the current teacher or an active member student" do
    other_classroom = Classroom.create!(teacher:, name: "Other", application_purpose: "Read", lifecycle_status: :active, approved_at: Time.current)
    other_post = other_classroom.classroom_jjaeks.create!(user: teacher, content: "Other post")
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to contain_exactly(post, other_post)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to contain_exactly(post)
    [ admin, nil ].each do |actor|
      expect(ClassroomJjaekPolicy::Scope.new(actor, ClassroomJjaek.all).resolve).to be_empty
      expect(described_class.new(actor, classroom).show?).to be(false)
    end

    student.update!(active: false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to be_empty
  end

  it "denies suspended access and gives only a qualified current teacher read access after closure" do
    post
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    expect(described_class.new(teacher, classroom).show?).to be(false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to be_empty

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Term ended")
    expect(described_class.new(teacher, classroom).show?).to be(true)
    expect(described_class.new(teacher, classroom).create?).to be(false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(described_class.new(admin, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to contain_exactly(post)

    teacher.update!(teacher: false)
    expect(described_class.new(teacher, classroom).show?).to be(false)
  end

  it "preserves own-comment editing and like removal on a tombstone during normal operation" do
    comment = post.comments.create!(user: teacher, content: "My comment")
    like = post.likes.create!(student:)
    expect(ClassroomJjaekPolicy.new(student, post).update?).to be(true)
    expect(ClassroomJjaekPolicy.new(teacher, post).destroy?).to be(false)
    expect(ClassroomCommentPolicy.new(student, comment).update?).to be(false)
    post.remove!

    expect(ClassroomCommentPolicy.new(teacher, comment).update?).to be(true)
    expect(ClassroomCommentPolicy.new(teacher, comment).create?).to be(false)
    expect(ClassroomLikePolicy.new(student, like).create?).to be(false)
    expect(ClassroomLikePolicy.new(student, like).destroy?).to be(true)
    expect(ClassroomLikePolicy.new(teacher, like).destroy?).to be(false)
  end
end
