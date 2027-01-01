require "rails_helper"

RSpec.describe ClassroomFeedPolicy, type: :policy do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-policy-owner@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-policy-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Classroom", description: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let(:student) { classroom.students.create!(name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:post) { classroom.classroom_jjaeks.create!(student:, content: "A post") }

  it "limits participation to the current teacher or student and grants administrators public investigation" do
    other_classroom = Classroom.create!(teacher:, name: "Other", description: "Read", lifecycle_status: :active, approved_at: Time.current)
    other_post = other_classroom.classroom_jjaeks.create!(user: teacher, content: "Other post")
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to contain_exactly(post, other_post)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to contain_exactly(post)
    expect(ClassroomJjaekPolicy::Scope.new(nil, ClassroomJjaek.all).resolve).to be_empty
    expect(described_class.new(nil, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(admin, ClassroomJjaek.all).resolve).to contain_exactly(post, other_post)
    expect(described_class.new(admin, classroom).read?).to be(true)
    expect(described_class.new(admin, classroom).show?).to be(false)
    expect(described_class.new(admin, classroom).create?).to be(false)

    student.update!(active: false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to be_empty
  end

  it "keeps the participant boundary during suspension and closure while allowing public investigation" do
    post
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    expect(described_class.new(teacher, classroom).show?).to be(false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to be_empty
    expect(described_class.new(admin, classroom).investigate?).to be(true)

    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Term ended")
    expect(described_class.new(teacher, classroom).show?).to be(true)
    expect(described_class.new(teacher, classroom).create?).to be(false)
    expect(described_class.new(student, classroom).show?).to be(false)
    expect(described_class.new(admin, classroom).show?).to be(false)
    expect(described_class.new(admin, classroom).investigate?).to be(true)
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

  it "keeps the classroom feed scope and direct private post checks aligned for each participant" do
    peer = classroom.students.create!(name: "Peer", student_number: 2, avatar_key: Student::AVATAR_KEYS.first)
    from_student = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Student to teacher")
    from_teacher = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Teacher to student")
    peer_post = classroom.classroom_jjaeks.create!(student: peer, target_user: teacher, content: "Peer to teacher")

    { teacher => [ post, from_student, from_teacher, peer_post ], student => [ post, from_student, from_teacher ],
      peer => [ post, peer_post ], admin => [ post ] }.each do |actor, expected|
      expect(ClassroomJjaekPolicy::Scope.new(actor, ClassroomJjaek.all).resolve).to match_array(expected)
      records = [ post, from_student, from_teacher, peer_post ]
      expect(records.select { |record| ClassroomJjaekPolicy.new(actor, record).show? }).to match_array(expected)
    end
  end

  it "keeps private posts read-only when the student is inactive, the class is closed, or the assignment has ended" do
    sent = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Private")
    received = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Reply")
    comment = sent.comments.create!(user: teacher, content: "Comment")
    like = sent.likes.create!(user: teacher)
    student.update!(active: false)

    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to match_array([ sent, received ])
    expect(ClassroomJjaekPolicy.new(teacher, sent.reload).show?).to be(true)
    expect(ClassroomJjaekPolicy.new(teacher, sent).update?).to be(false)
    expect(ClassroomCommentPolicy.new(teacher, comment.reload).update?).to be(false)
    expect(ClassroomLikePolicy.new(teacher, like.reload).destroy?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to be_empty

    student.update!(active: true)
    expect(ClassroomJjaekPolicy.new(student, sent.reload).interact?).to be(true)
    classroom.update!(operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    expect(ClassroomJjaekPolicy::Scope.new(teacher, ClassroomJjaek.all).resolve).to be_empty
    expect(ClassroomJjaekPolicy.new(teacher, sent.reload).show?).to be(false)
    classroom.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Term ended")
    expect(ClassroomJjaekPolicy.new(teacher, sent.reload).show?).to be(true)
    expect(ClassroomJjaekPolicy.new(teacher, sent).interact?).to be(false)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to be_empty

    replacement = User.create!(name: "Replacement", email: "classroom-policy-replacement@example.com", password: "password123!", teacher: true)
    classroom.update_columns(teacher_id: replacement.id, teacher_assignment_version: 2, lifecycle_status: :active, operation_suspended_at: nil)
    [ teacher, replacement ].each do |actor|
      expect(ClassroomJjaekPolicy::Scope.new(actor, ClassroomJjaek.all).resolve).to be_empty
      expect(ClassroomJjaekPolicy.new(actor, sent.reload).show?).to be(false)
      expect(ClassroomJjaekPolicy.new(actor, received.reload).show?).to be(false)
    end
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to contain_exactly(sent, received)
    [ sent, received ].each do |post|
      policy = ClassroomJjaekPolicy.new(student, post.reload)
      expect(policy.show?).to be(true)
      expect(policy.manage_existing_interaction?).to be(false)
    end

    student.update!(active: false)
    expect(ClassroomJjaekPolicy::Scope.new(student, ClassroomJjaek.all).resolve).to be_empty
    expect(ClassroomJjaekPolicy.new(student, sent.reload).show?).to be(false)
    expect(ClassroomJjaek.where(id: [ sent.id, received.id ]).count).to eq(2)
  end
end
