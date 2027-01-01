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

  def request_transfer(room = classroom, actor: teacher, target: replacement, expected_teacher_id: room.teacher_id,
                       expected_version: room.teacher_assignment_version)
    Classrooms::RequestTransfer.new(room, actor:, target_teacher: target, expected_teacher_id:,
                                    expected_teacher_assignment_version: expected_version).call!
  end

  def accept(transfer_request, actor: transfer_request.target_teacher)
    described_class.new(transfer_request, actor:).call!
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

    transfer_request = request_transfer
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(ClassroomPolicy.new(teacher, classroom).manage?).to be(true)
    expect(ClassroomPolicy.new(replacement, classroom).manage?).to be(false)
    expect(classroom.lifecycle_events).to be_empty

    expect { accept(transfer_request) }.not_to change { preserved_records.map { |record| record.reload.attributes } }
    expect(classroom.reload.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")).to eq(original_classroom)
    expect(classroom).to have_attributes(teacher: replacement, teacher_assignment_version: 2)
    expect(classroom.lifecycle_events.sole).to have_attributes(
      event_type: "teacher_transferred", teacher: replacement, previous_teacher: teacher, actor: teacher,
      transfer_authority: "classroom", previous_teacher_assignment_version: 1, teacher_assignment_version: 2,
      transfer_request:, created_at: classroom.updated_at
    )
    expect(transfer_request.reload).to have_attributes(status: "accepted", processed_by: replacement, processed_at: classroom.updated_at)
    expect(Notification.where(notifiable: classroom.lifecycle_events.sole)).to be_empty
  end

  it "allows only an administrator to transfer a suspended classroom and preserves the suspension" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    suspension = classroom.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")

    expect { request_transfer }.to raise_error(Pundit::NotAuthorizedError)
    transfer_request = request_transfer(actor: admin)
    expect { accept(transfer_request) }.to change { classroom.lifecycle_events.teacher_transferred.count }.by(1)
    expect(classroom.reload.attributes.except("teacher_id", "teacher_assignment_version", "updated_at")).to eq(suspension)
    expect(classroom.lifecycle_events.teacher_transferred.sole).to have_attributes(
      actor: admin, previous_teacher: teacher, teacher: replacement, transfer_authority: "platform",
      previous_teacher_assignment_version: 1, teacher_assignment_version: 2, transfer_request:
    )
    expect(transfer_request.reload.processed_by).to eq(replacement)
  end

  it "rejects unauthorized actors and classrooms outside active operation for either authority" do
    expect { request_transfer(actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    expect { request_transfer(actor: create_user("Other", teacher: true)) }.to raise_error(Pundit::NotAuthorizedError)
    %i[pending_approval rejected cancelled inactive].each do |lifecycle_status|
      room = create_classroom(teacher, lifecycle_status:, closed_at: Time.current, closure_reason: "Finished")
      [ teacher, admin ].each do |actor|
        expect { request_transfer(room, actor:) }.to raise_error(Pundit::NotAuthorizedError)
      end
      expect(room.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
      expect(room.lifecycle_events).to be_empty
    end
  end

  it "requires an eligible different teacher regardless of who transfers the classroom" do
    targets = [ teacher, admin, create_user("Member"), create_user("Suspended", teacher: true, suspended_at: Time.current),
                create_user("Withdrawn", teacher: true, withdrawn_at: Time.current) ]
    targets.each do |target|
      expect { request_transfer(target:) }.to raise_error(Pundit::NotAuthorizedError)
    end

    classroom.suspend_operation!(actor: admin, reason: "Review")
    targets.each do |target|
      expect { request_transfer(actor: admin, target:) }.to raise_error(Pundit::NotAuthorizedError)
    end
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "applies the existing quota to both authorities, counting pending and suspended classrooms" do
    create_classroom(replacement, lifecycle_status: :pending_approval)
    create_classroom(replacement, operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    create_classroom(replacement, lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    accept(request_transfer)
    expect(replacement.taught_classrooms.counted_towards_limit.count).to eq(3)

    second = create_classroom(teacher)
    expect { request_transfer(second) }.to raise_error(Pundit::NotAuthorizedError)
    second.suspend_operation!(actor: admin, reason: "Review")
    expect { request_transfer(second, actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
    expect(second.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(second.lifecycle_events.teacher_transferred).to be_empty
  end

  it "rejects stale teacher IDs and versions even when the original teacher returns" do
    accept(request_transfer)
    expect { request_transfer(actor: replacement, target: teacher, expected_teacher_id: teacher.id) }.to raise_error(Classrooms::RequestTransfer::StaleAction)
    accept(request_transfer(actor: replacement, target: teacher))
    expect { request_transfer(expected_version: 1) }.to raise_error(Classrooms::RequestTransfer::StaleAction)

    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 3)
    expect(classroom.lifecycle_events.teacher_transferred.order(:id).pluck(:teacher_assignment_version)).to eq([ 2, 3 ])
  end

  it "rolls back the assignment and audit row on failure even when the caller rescues inside a transaction" do
    transfer_request = request_transfer
    allow(ClassroomLifecycleEvent).to receive(:create!).and_wrap_original do |create_event, *arguments|
      create_event.call(*arguments)
      raise ActiveRecord::RecordInvalid
    end

    Classroom.transaction do
      expect { accept(transfer_request) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
      expect(classroom.lifecycle_events.teacher_transferred).to be_empty
      expect(transfer_request.reload).to have_attributes(status: "pending", processed_by: nil, processed_at: nil)
    end
  end

  it "allows one pending request and enforces that limit at the database even outside the service" do
    transfer_request = request_transfer
    expect { request_transfer }.to raise_error(Classrooms::RequestTransfer::PendingRequest)
    expect {
      ClassroomTransferRequest.transaction(requires_new: true) { transfer_request.dup.save! }
    }.to raise_error(ActiveRecord::RecordNotUnique)
    expect(classroom.transfer_requests.pending).to contain_exactly(transfer_request)
  end

  it "allows only the designated teacher to accept, and processes the request only once" do
    expect { described_class.new(classroom, actor: teacher).call! }.to raise_error(Pundit::NotAuthorizedError)
    transfer_request = request_transfer
    expect { accept(transfer_request, actor: teacher) }.to raise_error(Pundit::NotAuthorizedError)
    expect { accept(transfer_request, actor: create_user("Other", teacher: true)) }.to raise_error(Pundit::NotAuthorizedError)
    accept(transfer_request)
    expect { accept(transfer_request) }.to raise_error(described_class::StaleAction)
    expect { described_class.new(transfer_request, actor: teacher).cancel! }.to raise_error(described_class::StaleAction)
    expect(classroom.reload.teacher_assignment_version).to eq(2)
  end

  it "rejects acceptance when the pending request no longer matches the assignment version" do
    transfer_request = request_transfer
    classroom.update!(teacher_assignment_version: 2)
    expect { accept(transfer_request) }.to raise_error(described_class::StaleAction)

    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 2)
    expect(transfer_request.reload).to be_pending
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "rechecks the requesting authority and target qualification at acceptance" do
    transfer_request = request_transfer
    target = replacement
    target.update_column(:teacher, false)
    expect { accept(transfer_request) }.to raise_error(Pundit::NotAuthorizedError)

    target.update_column(:teacher, true)
    teacher.update_column(:teacher, false)
    expect { accept(transfer_request) }.to raise_error(Pundit::NotAuthorizedError)
    expect(transfer_request.reload).to be_pending
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "lets only the target reject and only the requester cancel, preserving both outcomes" do
    rejected = request_transfer
    expect { described_class.new(rejected, actor: teacher).reject! }.to raise_error(Pundit::NotAuthorizedError)
    expect { described_class.new(rejected, actor: replacement).cancel! }.to raise_error(Pundit::NotAuthorizedError)
    described_class.new(rejected, actor: replacement).reject!
    expect(rejected.reload).to have_attributes(status: "rejected", processed_by: replacement, processed_at: be_present)
    expect { accept(rejected) }.to raise_error(described_class::StaleAction)
    expect { rejected.update!(status: :pending) }.to raise_error(ActiveRecord::RecordInvalid)
    expect { rejected.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)

    cancelled = request_transfer
    described_class.new(cancelled, actor: teacher).cancel!
    expect(cancelled.reload).to have_attributes(status: "cancelled", processed_by: teacher, processed_at: be_present, cancellation_reason: nil)
    expect { described_class.new(cancelled, actor: replacement).reject! }.to raise_error(described_class::StaleAction)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "keeps the request pending when the target reaches quota before accepting" do
    transfer_request = request_transfer
    other_classrooms = Array.new(3) { create_classroom(replacement) }

    expect { accept(transfer_request) }.to raise_error(Pundit::NotAuthorizedError)
    expect(transfer_request.reload).to have_attributes(status: "pending", processed_at: nil)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    other_classrooms.first.close_operation!(actor: replacement, reason: "Term finished")
    accept(transfer_request)
    expect(transfer_request.reload).to be_accepted
  end
end
