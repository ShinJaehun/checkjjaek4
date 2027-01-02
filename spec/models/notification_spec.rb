require "rails_helper"

RSpec.describe Notification, type: :model do
  let(:recipient) { User.create!(name: "Recipient", email: "notification-recipient@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:actor) { User.create!(name: "Actor", email: "notification-actor@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:jjaek) { actor.jjaeks.create!(content: "Notification source") }

  it "keeps notification action enum values append-only" do
    expect(described_class.actions).to eq(
      "book_friendship_requested" => 0,
      "profile_jjaek_created" => 1,
      "comment_created" => 2,
      "requote_created" => 3,
      "user_account_suspended" => 4,
      "user_account_restored" => 5,
      "group_operation_suspended" => 6,
      "group_operation_restored" => 7,
      "jjaek_hidden" => 8,
      "jjaek_restored" => 9,
      "comment_hidden" => 10,
      "comment_restored" => 11,
      "group_member_activity_suspended" => 12,
      "group_member_activity_restored" => 13,
      "group_opening_requested" => 14,
      "group_opening_approved" => 15,
      "group_operations_closed" => 16,
      "group_reactivation_requested" => 17,
      "group_reactivation_approved" => 18,
      "group_admin_role_revoked" => 19,
      "group_admin_role_granted" => 20,
      "group_membership_requested_to_join" => 21,
      "group_membership_approved" => 22,
      "group_membership_request_rejected" => 23,
      "group_membership_invited" => 24,
      "group_membership_invitation_accepted" => 25,
      "group_membership_invitation_declined" => 26,
      "group_membership_invitation_revoked" => 27,
      "group_membership_join_request_cancelled" => 28,
      "group_membership_removed" => 29,
      "group_member_banned" => 30,
      "group_member_unbanned" => 31,
      "book_friendship_accepted" => 32,
      "group_opening_rejected" => 33,
      "group_opening_cancelled" => 34,
      "group_reactivation_rejected" => 35,
      "group_reactivation_withdrawn" => 36,
      "announcement_published" => 37,
      "classroom_opening_requested" => 38,
      "classroom_opening_approved" => 39,
      "classroom_opening_rejected" => 40,
      "classroom_opening_cancelled" => 41,
      "classroom_operation_suspended" => 42,
      "classroom_operation_restored" => 43,
      "classroom_operations_closed" => 44,
      "classroom_automatically_closed" => 45,
      "classroom_private_jjaek_created" => 46,
      "classroom_private_comment_created" => 47,
      "classroom_jjaek_hidden" => 48,
      "classroom_jjaek_restored" => 49,
      "classroom_comment_hidden" => 50,
      "classroom_comment_restored" => 51,
      "classroom_transfer_requested" => 52,
      "classroom_transfer_completed" => 53,
      "classroom_transfer_rejected" => 54,
      "classroom_transfer_cancelled" => 55,
      "classroom_transfer_auto_cancelled" => 56,
      "classroom_operation_restoration_requested" => 57,
      "group_admin_transfer_requested" => 58,
      "group_admin_transfer_completed" => 59,
      "group_admin_transfer_rejected" => 60,
      "group_admin_transfer_cancelled" => 61,
      "group_admin_transfer_auto_cancelled" => 62
    )
  end

  it "requires recipient, actor, action, and notifiable" do
    notification = described_class.new

    expect(notification).not_to be_valid
    expect(notification.errors[:recipient]).to be_present
    expect(notification.errors[:actor]).to be_present
    expect(notification.errors[:action]).to be_present
    expect(notification.errors[:notifiable]).to be_present
  end

  it "treats nil read_at as unread" do
    notification = described_class.create!(
      recipient:,
      actor:,
      action: :profile_jjaek_created,
      notifiable: jjaek
    )

    expect(notification).to be_unread
  end

  it "returns only unread notifications from unread scope" do
    unread = described_class.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek)
    read = described_class.create!(recipient:, actor:, action: :requote_created, notifiable: actor.jjaeks.create!(content: "Read"), read_at: Time.current)

    expect(described_class.unread).to include(unread)
    expect(described_class.unread).not_to include(read)
  end

  it "orders recent notifications first" do
    older = described_class.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek, created_at: 2.days.ago)
    newer = described_class.create!(recipient:, actor:, action: :requote_created, notifiable: actor.jjaeks.create!(content: "Newer"), created_at: 1.day.ago)

    expect(described_class.recent).to eq([ newer, older ])
  end

  it "classifies only the five social actions for deletion from other inboxes on withdrawal" do
    expect(described_class::PERSONAL_INTERACTION_ACTIONS.map { |action| described_class.actions.fetch(action) })
      .to contain_exactly(0, 1, 2, 3, 32)
  end

  it "rechecks the recipient after locking even when the caller loaded them before withdrawal" do
    stale_recipient = User.find(recipient.id)
    group = Group.create!(group_admin: actor, name: "Notification club", lifecycle_status: :active)
    event = group.group_membership_events.create!(user: recipient, actor:, event_type: :invitation_revoked)
    Users::WithdrawAccount.new(recipient, current_password: "password123!").call!

    expect(stale_recipient).not_to be_withdrawn
    expect(described_class.notify_once(recipient: stale_recipient, actor:, action: :group_membership_invitation_revoked,
                                      notifiable: event)).to be_nil
    expect(described_class.where(notifiable: event)).to be_empty
  end

  it "stores a notification only once for the same recipient, actor, action and source" do
    2.times { described_class.notify_once(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek) }

    expect(described_class.where(recipient:).count).to eq(1)
  end

  it "distinguishes User and Student identities with matching IDs and deduplicates each direction in PostgreSQL" do
    actor.update!(teacher: true)
    classroom = Classroom.create!(teacher: actor, name: "Notification classroom", description: "Read",
                                  lifecycle_status: :active, approved_at: Time.current)
    student = classroom.students.create!(id: actor.id, name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    post = classroom.classroom_jjaeks.create!(user: actor, target_student: student, content: "Private")
    event = { action: :classroom_private_jjaek_created, notifiable: post }

    2.times do
      described_class.notify_once(recipient: student, actor:, **event)
      described_class.notify_once(recipient: actor, actor: student, **event)
    end
    expect(described_class.where(notifiable: post).count).to eq(2)
    expect(described_class.find_by!(notifiable: post, recipient_student: student).actor).to eq(actor)
    expect(described_class.find_by!(notifiable: post, recipient: actor).actor_student).to eq(student)

    [
      { recipient_student_id: student.id, actor_id: actor.id },
      { recipient_id: actor.id, actor_student_id: student.id }
    ].each do |participants|
      expect {
        described_class.transaction(requires_new: true) do
          described_class.insert_all!([ participants.merge(action: 46, notifiable_type: "ClassroomJjaek", notifiable_id: post.id) ])
        end
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  it "requires exactly one typed recipient and exactly one typed actor in the model and database" do
    classroom = Classroom.create!(teacher: actor, name: "Classroom", description: "Read",
                                  lifecycle_status: :active, approved_at: Time.current)
    student = classroom.students.create!(name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    invalid = [
      [ { actor_id: actor.id }, /notifications_one_recipient/ ],
      [ { actor_id: actor.id, recipient_id: recipient.id, recipient_student_id: student.id }, /notifications_one_recipient/ ],
      [ { recipient_id: recipient.id }, /notifications_valid_actor/ ],
      [ { actor_id: actor.id, actor_student_id: student.id, recipient_id: recipient.id }, /notifications_valid_actor/ ]
    ]
    invalid.each do |participants, constraint|
      expect(described_class.new(notifiable: jjaek, action: :profile_jjaek_created, **participants)).to be_invalid
      expect {
        described_class.transaction(requires_new: true) do
          described_class.insert_all!([ participants.merge(action: 1, notifiable_type: "Jjaek", notifiable_id: jjaek.id) ])
        end
      }.to raise_error(ActiveRecord::StatementInvalid, constraint)
    end
  end

  it "rejects self notifications for either actor type independently of matching cross-type IDs" do
    classroom = Classroom.create!(teacher: actor, name: "Classroom", description: "Read",
                                  lifecycle_status: :active, approved_at: Time.current)
    student = classroom.students.create!(name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    [ { actor_id: actor.id, recipient_id: actor.id }, { actor_student_id: student.id, recipient_student_id: student.id } ].each do |participants|
      expect(described_class.new(notifiable: jjaek, action: :profile_jjaek_created, **participants)).to be_invalid
      expect {
        described_class.transaction(requires_new: true) do
          described_class.insert_all!([ participants.merge(action: 1, notifiable_type: "Jjaek", notifiable_id: jjaek.id) ])
        end
      }.to raise_error(ActiveRecord::StatementInvalid, /notifications_no_self_notification/)
    end
  end

  it "does not notify a profile jjaek recipient when the jjaek is not visible to them" do
    hidden_jjaek = actor.jjaeks.build(
      target_user: recipient,
      content: "Hidden profile context",
      visibility: :private_jjaek,
      hidden_at: Time.current
    )
    hidden_jjaek.save!

    expect {
      described_class.notify_profile_jjaek_created(hidden_jjaek)
    }.not_to change(described_class, :count)
  end

  it "notifies a group Jjaek author only while the source is visible" do
    group_admin = User.create!(name: "Group admin", email: "notification-group-admin@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Notifications", group_type: :private_group)
    author_membership = group.group_memberships.create!(user: recipient, status: :active)
    group.group_memberships.create!(user: actor, status: :active)
    group_jjaek = recipient.jjaeks.create!(group:, content: "Group source")
    visible_comment = group_jjaek.comments.create!(user: actor, content: "Visible")

    expect {
      described_class.notify_comment_created(visible_comment)
    }.to change(described_class, :count).by(1)

    author_membership.destroy!
    hidden_comment = group_jjaek.comments.create!(user: actor, content: "Hidden")
    expect {
      described_class.notify_comment_created(hidden_comment)
    }.not_to change(described_class, :count)
  end

  it "does not notify an author about their own group comment" do
    group = Group.create!(lifecycle_status: :active, group_admin: recipient, name: "Own comments", group_type: :public_group)
    group_jjaek = recipient.jjaeks.create!(group:, content: "Own source")
    own_comment = group_jjaek.comments.create!(user: recipient, content: "Own")

    expect {
      described_class.notify_comment_created(own_comment)
    }.not_to change(described_class, :count)
  end
end
