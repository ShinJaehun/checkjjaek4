require "rails_helper"

RSpec.describe ClassroomJjaek, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-model@example.com", password: "password123!", teacher: true) }
  let(:other_user) { User.create!(name: "Other", email: "classroom-model-other@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", description: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let(:other_classroom) { Classroom.create!(teacher:, name: "Other", description: "Read", lifecycle_status: :active, approved_at: Time.current) }
  let(:student) { classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:outsider) { other_classroom.students.create!(name: "Other student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:post) { classroom.classroom_jjaeks.create!(student:, content: "A #BOOK #book #책") }

  it "validates student classroom and the current teacher on all new content" do
    invalid_records = [
      classroom.classroom_jjaeks.build(student: outsider, content: "Post"),
      classroom.classroom_jjaeks.build(user: other_user, content: "Post"),
      post.comments.build(student: outsider, content: "Comment"),
      post.comments.build(user: other_user, content: "Comment"),
      post.likes.build(student: outsider),
      post.likes.build(user: other_user)
    ]
    expect(invalid_records).to all(be_invalid)

    classroom.update_column(:teacher_id, other_user.id)
    expect(post.reload.student_id).to eq(student.id)
    historical = classroom.classroom_jjaeks.create!(user: other_user, content: "Historical")
    classroom.update_column(:teacher_id, teacher.id)
    expect(historical.reload.user_id).to eq(other_user.id)
  end

  it "enforces exactly one actor and actor foreign keys in PostgreSQL" do
    rows = {
      described_class => { classroom_id: classroom.id, content: "Post" },
      ClassroomComment => { classroom_jjaek_id: post.id, content: "Comment" },
      ClassroomLike => { classroom_jjaek_id: post.id }
    }
    rows.each do |model, attributes|
      [ {}, { student_id: student.id, user_id: teacher.id } ].each do |actor|
        expect {
          model.transaction(requires_new: true) { model.insert_all!([ attributes.merge(actor) ]) }
        }.to raise_error(ActiveRecord::StatementInvalid, /one_actor/)
      end
      expect {
        model.transaction(requires_new: true) { model.insert_all!([ attributes.merge(student_id: -1) ]) }
      }.to raise_error(ActiveRecord::InvalidForeignKey)
    end
  end

  it "accepts only private targets on the other side of the current classroom relationship" do
    expect(classroom.classroom_jjaeks.build(student:, target_user: teacher, content: "To teacher")).to be_valid
    expect(classroom.classroom_jjaeks.build(user: teacher, target_student: student, content: "To student")).to be_valid

    invalid_targets = [
      { student:, target_user: other_user },
      { student:, target_student: student },
      { student:, target_user: teacher, target_student: student },
      { user: teacher, target_user: teacher },
      { user: teacher, target_student: outsider }
    ]
    expect(invalid_targets.map { |actors| classroom.classroom_jjaeks.build(content: "Private", **actors) }).to all(be_invalid)
    expect(classroom.classroom_jjaeks.build(student:, target_user_id: -1, content: "Missing")).to be_invalid

    student.update!(active: false)
    expect(classroom.classroom_jjaeks.build(user: teacher, target_student: student, content: "Inactive")).to be_invalid
  end

  it "enforces private target shape and foreign keys even for direct inserts" do
    row = { classroom_id: classroom.id, content: "Direct", teacher_assignment_version: classroom.teacher_assignment_version }
    [
      { user_id: teacher.id, target_user_id: teacher.id },
      { student_id: student.id, target_student_id: student.id },
      { student_id: student.id, target_user_id: teacher.id, target_student_id: student.id }
    ].each do |actors|
      expect {
        described_class.transaction(requires_new: true) { described_class.insert_all!([ row.merge(actors) ]) }
      }.to raise_error(ActiveRecord::StatementInvalid, /classroom_jjaeks_valid_target/)
    end
    expect {
      described_class.transaction(requires_new: true) do
        described_class.insert_all!([ row.merge(student_id: student.id, target_user_id: -1) ])
      end
    }.to raise_error(ActiveRecord::InvalidForeignKey)
  end

  it "records the current assignment version at creation only for private posts" do
    expect(classroom.teacher_assignment_version).to eq(1)
    classroom.update!(teacher_assignment_version: 3)
    sent = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private", teacher_assignment_version: 1)
    received = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Private reply")

    expect([ sent.reload.teacher_assignment_version, received.reload.teacher_assignment_version ]).to eq([ 3, 3 ])
    expect(post.reload.teacher_assignment_version).to be_nil
  end

  it "enforces which posts can store a teacher assignment version" do
    row = { classroom_id: classroom.id, student_id: student.id, content: "Direct" }
    [ { teacher_assignment_version: 1 }, { target_user_id: teacher.id },
      { target_user_id: teacher.id, teacher_assignment_version: -1 } ].each do |attributes|
      expect {
        described_class.transaction(requires_new: true) { described_class.insert_all!([ row.merge(attributes) ]) }
      }.to raise_error(ActiveRecord::StatementInvalid, /classroom_jjaeks_valid_teacher_assignment_version/)
    end

    expect {
      Classroom.transaction(requires_new: true) { classroom.update_column(:teacher_assignment_version, 0) }
    }.to raise_error(ActiveRecord::StatementInvalid, /classrooms_positive_teacher_assignment_version/)
  end

  it "keeps the conversation identities and classroom immutable after creation" do
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private")
    { target_user_id: nil, target_student_id: student.id, student_id: outsider.id, user_id: teacher.id,
      classroom_id: other_classroom.id, teacher_assignment_version: 2 }.each do |field, value|
      expect { private_post.reload.update_columns(field => value) }.to raise_error(ActiveRecord::ActiveRecordError, /readonly/)
    end
    expect { post.update_columns(target_user_id: teacher.id) }.to raise_error(ActiveRecord::ActiveRecordError, /readonly/)
    expect(private_post.reload.recipient).to eq(teacher)
  end

  it "enforces one like per actor independently for teachers and students" do
    [ { student_id: student.id }, { user_id: teacher.id } ].each do |actor|
      row = actor.merge(classroom_jjaek_id: post.id)
      ClassroomLike.insert_all!([ row ])
      expect {
        ClassroomLike.transaction(requires_new: true) { ClassroomLike.insert_all!([ row ]) }
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end
    expect(post.likes.count).to eq(2)
  end

  it "enforces one attachment per book and position within the allowed range" do
    book = Book.create!(title: "First")
    other_book = Book.create!(title: "Second")
    row = { classroom_jjaek_id: post.id, book_id: book.id, position: 0 }
    ClassroomJjaekBook.insert_all!([ row ])

    [ row.merge(position: 1), row.merge(book_id: other_book.id) ].each do |invalid|
      expect {
        ClassroomJjaekBook.transaction(requires_new: true) { ClassroomJjaekBook.insert_all!([ invalid ]) }
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end
    expect {
      ClassroomJjaekBook.transaction(requires_new: true) do
        ClassroomJjaekBook.insert_all!([ row.merge(book_id: other_book.id, position: 5) ])
      end
    }.to raise_error(ActiveRecord::StatementInvalid, /position_range/)
  end

  it "normalizes hashtags, replaces them on editing, and keeps tag names out of the general catalog" do
    expect(post.classroom_jjaek_tags.pluck(:name)).to match_array(%w[book 책])
    post.update!(content: "#new #NEW")
    expect(post.classroom_jjaek_tags.pluck(:name)).to eq([ "new" ])
    expect(Tag.where(name: %w[book 책 new])).to be_empty
    expect(post.edit_version).to eq(1)
    expect(post.content_edited_at).to be_present
  end

  it "removes unattached discussions outright and preserves comments and likes on a tombstone" do
    empty = classroom.classroom_jjaeks.create!(user: teacher, content: "Delete #empty")
    empty.remove!
    expect(described_class.exists?(empty.id)).to be(false)
    expect(ClassroomJjaekTag.where(name: "empty")).to be_empty

    book = Book.create!(title: "Attached")
    post.save_with_books!([ book ])
    comment = post.comments.create!(user: teacher, content: "Keep me")
    like = post.likes.create!(student:)
    post.remove!

    expect(post.reload).to have_attributes(content: nil, deleted?: true)
    expect(post.comments).to contain_exactly(comment)
    expect(post.likes).to contain_exactly(like)
    expect(post.attached_books).to be_empty
    expect(post.classroom_jjaek_tags).to be_empty
    expect(post.comments.build(student:, content: "New")).to be_invalid
    expect(post.likes.build(user: teacher)).to be_invalid
    expect(Book.exists?(book.id)).to be(true)
  end
end
