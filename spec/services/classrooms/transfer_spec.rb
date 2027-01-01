require "rails_helper"

RSpec.describe Classrooms::Transfer do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:replacement) { create_user("Replacement", teacher: true) }
  let(:admin) { create_user("Admin", global_admin: true) }
  let(:classroom) { create_classroom(teacher) }

  def create_user(name, **attributes)
    User.create!(name:, email: "classroom-transfer-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher, **attributes)
    Classroom.create!({ teacher:, lifecycle_status: :active, name: "Readers", approved_at: Time.current }.merge(attributes))
  end

  def transfer(room = classroom, actor: teacher, target: replacement, expected_teacher_id: room.teacher_id,
               expected_version: room.teacher_assignment_version)
    described_class.new(room, actor:, target_teacher: target, expected_teacher_id:,
                        expected_teacher_assignment_version: expected_version).call!
  end

  it "changes only the assignment, preserving student authentication, discussions, library, and notifications" do
    student = classroom.students.create!(name: "Reader", student_number: 1,
                                         avatar_key: Student::AVATAR_KEYS.first, student_pin: "0123")
    public_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Public post")
    public_comment = public_post.comments.create!(student:, content: "Public response")
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private post")
    private_comment = private_post.comments.create!(user: teacher, content: "Private response")
    entry = student.student_bookshelf_entries.create!(book: Book.create!(title: "Library book"))
    entry.student_book.update!(status: :reading)
    notification = Notification.notify_once(recipient: student, actor: teacher,
      action: :classroom_private_comment_created, notifiable: private_comment)
    notification.update!(read_at: Time.current)
    preserved_records = [ student, public_post, public_comment, private_post, private_comment, entry, entry.student_book,
                          entry.student_book_activities.sole, notification ]
    original_classroom = classroom.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")

    expect { transfer }.not_to change { preserved_records.map { |record| record.reload.attributes } }
    expect(classroom.reload.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")).to eq(original_classroom)
    expect(classroom).to have_attributes(teacher: replacement, teacher_assignment_version: 2)
    expect(classroom.lifecycle_events.sole).to have_attributes(
      event_type: "teacher_transferred", teacher: replacement, previous_teacher: teacher, actor: teacher,
      transfer_authority: "classroom", previous_teacher_assignment_version: 1, teacher_assignment_version: 2,
      created_at: classroom.updated_at
    )
    expect(Notification.where(notifiable: classroom.lifecycle_events.sole)).to be_empty
  end

  it "allows only an administrator to transfer a suspended classroom and preserves the suspension" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    suspension = classroom.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")

    expect { transfer }.to raise_error(Pundit::NotAuthorizedError)
    expect { transfer(actor: admin) }.to change { classroom.lifecycle_events.teacher_transferred.count }.by(1)
    expect(classroom.reload.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")).to eq(suspension)
    expect(classroom.lifecycle_events.teacher_transferred.sole).to have_attributes(
      actor: admin, previous_teacher: teacher, teacher: replacement, transfer_authority: "platform",
      previous_teacher_assignment_version: 1, teacher_assignment_version: 2
    )
  end

  it "rejects unauthorized actors and classrooms outside active operation for either authority" do
    expect { transfer(actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    expect { transfer(actor: create_user("Other", teacher: true)) }.to raise_error(Pundit::NotAuthorizedError)
    %i[pending_approval rejected cancelled inactive].each do |lifecycle_status|
      room = create_classroom(teacher, lifecycle_status:, closed_at: Time.current, closure_reason: "Finished")
      [ teacher, admin ].each do |actor|
        expect { transfer(room, actor:) }.to raise_error(Pundit::NotAuthorizedError)
      end
      expect(room.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
      expect(room.lifecycle_events).to be_empty
    end
  end

  it "requires an eligible different teacher regardless of who transfers the classroom" do
    targets = [ teacher, admin, create_user("Member"), create_user("Suspended", teacher: true, suspended_at: Time.current),
                create_user("Withdrawn", teacher: true, withdrawn_at: Time.current) ]
    targets.each do |target|
      expect { transfer(target:) }.to raise_error(Pundit::NotAuthorizedError)
    end

    classroom.suspend_operation!(actor: admin, reason: "Review")
    targets.each do |target|
      expect { transfer(actor: admin, target:) }.to raise_error(Pundit::NotAuthorizedError)
    end
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "applies the existing quota to both authorities, counting pending and suspended classrooms" do
    create_classroom(replacement, lifecycle_status: :pending_approval)
    create_classroom(replacement, operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    create_classroom(replacement, lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    transfer
    expect(replacement.taught_classrooms.counted_towards_limit.count).to eq(3)

    second = create_classroom(teacher)
    expect { transfer(second) }.to raise_error(Pundit::NotAuthorizedError)
    second.suspend_operation!(actor: admin, reason: "Review")
    expect { transfer(second, actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    expect(second.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(second.lifecycle_events.teacher_transferred).to be_empty
  end

  it "rejects stale teacher IDs and versions even when the original teacher returns" do
    transfer
    expect { transfer(actor: replacement, target: teacher, expected_teacher_id: teacher.id) }.to raise_error(described_class::StaleAction)
    transfer(actor: replacement, target: teacher)
    expect { transfer(expected_version: 1) }.to raise_error(described_class::StaleAction)

    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 3)
    expect(classroom.lifecycle_events.teacher_transferred.order(:id).pluck(:teacher_assignment_version)).to eq([ 2, 3 ])
  end

  it "rolls back the assignment and audit row on failure even when the caller rescues inside a transaction" do
    allow(ClassroomLifecycleEvent).to receive(:create!).and_wrap_original do |create_event, *arguments|
      create_event.call(*arguments)
      raise ActiveRecord::RecordInvalid
    end

    Classroom.transaction do
      expect { transfer }.to raise_error(ActiveRecord::RecordInvalid)
      expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
      expect(classroom.lifecycle_events.teacher_transferred).to be_empty
    end
  end
end
