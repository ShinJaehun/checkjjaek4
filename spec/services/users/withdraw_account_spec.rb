require "rails_helper"

RSpec.describe Users::WithdrawAccount do
  include ActiveJob::TestHelper

  let(:password) { "password123!" }
  let(:user) { User.create!(name: "Leaving", email: "leaving@example.com", password: password, password_confirmation: password) }
  let(:other) { User.create!(name: "Other", email: "withdrawal-other@example.com", password: password, password_confirmation: password) }

  %i[rejected cancelled].each do |status|
    it "preserves #{status} applications and their history when the applicant withdraws" do
      group = Group.create!(group_admin: user, name: "Past application", application_purpose: "Read")
      opening = group.lifecycle_events.create!(actor: user, event_type: :opening_requested, detail: "Read")
      group.update!(lifecycle_status: status)
      decision = group.lifecycle_events.create!(actor: other, event_type: status == :rejected ? :opening_rejected : :opening_cancelled,
                                               detail: status == :rejected ? "Clarify the plan" : nil)

      described_class.new(user, current_password: password).call!

      expect(user.reload).to be_withdrawn
      expect(group.reload.lifecycle_status).to eq(status.to_s)
      expect(group.group_admin).to eq(user)
      expect(group.lifecycle_events).to contain_exactly(opening, decision)
      expect(group.group_memberships).to be_empty
    end
  end

  def attach_avatar(account)
    File.open(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")) do |file|
      account.avatar.attach(io: file, filename: "avatar.png", content_type: "image/png")
    end
  end

  it "purges the uploaded avatar after successful withdrawal" do
    attach_avatar(user)
    blob_id = user.avatar.blob.id

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      described_class.new(user, current_password: password).call!
    end

    expect(user.reload).to be_withdrawn
    expect(user.avatar).not_to be_attached
    expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
  end

  it "preserves the avatar when withdrawal fails and rolls back" do
    invitation = RegistrationInvitation.new(email: "leaving@example.com", invited_by: other)
    invitation.issue_token!
    invitation.save!
    invitation.update!(consumed_at: Time.current, user: user)
    attach_avatar(user)
    blob_id = user.avatar.blob.id
    allow_any_instance_of(described_class).to receive(:clean_personal_reading_data!).and_raise("cleanup failed")

    expect {
      described_class.new(user, current_password: password).call!
    }.to raise_error("cleanup failed")

    expect(user.reload).not_to be_withdrawn
    expect(invitation.reload).to have_attributes(email: "leaving@example.com", user_id: user.id)
    expect(user.avatar.blob.id).to eq(blob_id)
    expect(ActiveStorage::Blob.exists?(blob_id)).to be(true)
  end

  it "does not purge the avatar before an outer transaction commits" do
    attach_avatar(user)
    blob_id = user.avatar.blob.id

    User.transaction do
      described_class.new(user, current_password: password).call!
      raise ActiveRecord::Rollback
    end

    expect(user.reload).not_to be_withdrawn
    expect(user.avatar.blob.id).to eq(blob_id)
    expect(ActiveStorage::Blob.exists?(blob_id)).to be(true)
  end

  it "anonymizes the user, preserves social content, and removes relationships and reading operations data" do
    original_email = user.email
    book = Book.create!(title: "Withdrawal book", authors_text: "Author")
    jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "Preserved Jjaek")
    comment = user.comments.create!(jjaek: other.jjaeks.create!(content: "Conversation"), content: "Preserved comment")
    profile_context = other.jjaeks.create!(target_user: user, content: "Preserved profile context", visibility: :public_jjaek)
    user.active_follows.create!(followee: other)
    other.active_follows.create!(followee: user)
    user.requested_book_friendships.create!(addressee: other)
    third = User.create!(name: "Third", email: "withdrawal-third@example.com", password: password, password_confirmation: password)
    third.requested_book_friendships.create!(addressee: user, status: :accepted)
    user.likes.create!(jjaek: comment.jjaek)
    Notification.create!(recipient: user, actor: other, action: :comment_created, notifiable: comment)
    Notification.create!(recipient: other, actor: user, action: :profile_jjaek_created, notifiable: jjaek)
    entry = user.bookshelf_entries.create!(book: book, bookshelf: user.default_bookshelf, position: 1)
    user.book_activities.create!(book: book, bookshelf_entry: entry, action: :added_to_shelf)
    retained_book = Book.create!(title: "Previously shelved book")
    removed_entry = user.bookshelf_entries.create!(book: retained_book)
    sticker = StickerDefinition.create!(key: "withdrawal_reading", name: "Withdrawal sticker")
    removed_entry.user_book.sticker_definitions << sticker
    user.book_activities.create!(book: retained_book, bookshelf_entry: removed_entry, action: :added_to_shelf)
    removed_entry.destroy!
    group = Group.create!(lifecycle_status: :active, group_admin: other, name: "Joined", group_type: :public_group)
    group.group_memberships.create!(user: user, status: :active)

    described_class.new(user, current_password: password).call!

    expect(user.reload).to be_withdrawn
    expect(user.name).to eq("탈퇴한 사용자")
    expect(user.email).to match(/\Awithdrawn-#{user.id}-.*@users\.invalid\z/)
    expect(user.email).not_to eq(original_email)
    expect(user.default_avatar_index).to be_nil
    expect(jjaek.reload.user).to eq(user)
    expect(comment.reload.user).to eq(user)
    expect(profile_context.reload.target_user).to eq(user)
    expect(Follow.where("follower_id = :id OR followee_id = :id", id: user.id)).to be_empty
    expect(BookFriendship.where("requester_id = :id OR addressee_id = :id", id: user.id)).to be_empty
    expect(user.likes).to be_empty
    expect(Notification.where("recipient_id = :id OR actor_id = :id", id: user.id)).to be_empty
    expect(user.group_memberships).to be_empty
    expect(user.bookshelves).to be_empty
    expect(user.bookshelf_entries).to be_empty
    expect(user.user_books).to be_empty
    expect(sticker.user_book_stickers).to be_empty
    expect(user.book_activities).to be_empty
    expect(Book.exists?(book.id)).to be(true)
    expect(Book.exists?(retained_book.id)).to be(true)
  end

  it "keeps official notices for other recipients and applies the existing inbox cleanup exceptions" do
    user.update!(teacher: true)
    classroom = Classroom.create!(teacher: user, name: "Past classroom", lifecycle_status: :active, approved_at: Time.current)
    student = classroom.students.create!(name: "Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    private_post = classroom.classroom_jjaeks.create!(user:, target_student: student, content: "Private discussion")
    private_reply = private_post.comments.create!(student:, content: "Private reply")
    incoming_private = Notification.notify_once(recipient: user, actor: student, action: :classroom_private_comment_created,
                                                notifiable: private_reply)
    outgoing_private = Notification.notify_once(recipient: student, actor: user, action: :classroom_private_jjaek_created,
                                                notifiable: private_post)
    public_post = classroom.classroom_jjaeks.create!(student:, content: "Public classroom post")
    classroom_action = Classrooms::ModerateContent.new(public_post, actor: user, operation: "hide",
                                                      public_reason: "other").call!
    classroom_notice = Notification.find_by!(recipient_student: student, notifiable: classroom_action)
    classroom.close_operation!(actor: user, reason: "Term finished")

    group = Group.create!(group_admin: user, name: "Past club", lifecycle_status: :active, group_type: :public_group)
    group.group_memberships.create!(user: other, status: :active)
    post = other.jjaeks.create!(group:, content: "Club post")
    Jjaeks::Hide.new(post, actor: user, public_reason: "other").call!
    moderation_notice = Notification.find_by!(recipient: other, notifiable: post.current_hide_action)
    group.update!(lifecycle_status: :inactive, closure_reason: "Club finished", closed_at: Time.current)
    event = group.lifecycle_events.create!(actor: user, event_type: :operations_closed)
    lifecycle_notice = Notification.notify_once(recipient: other, actor: user, action: :group_operations_closed, notifiable: event)
    announcement = Announcement.create!(author: user, group:, title: "Club notice", body: "Details")
    announcement_notice = Notification.create!(recipient: other, actor: user, action: :announcement_published, notifiable: announcement)
    own_notice = Notification.create!(recipient: user, actor: user, action: :announcement_published, notifiable: announcement)

    described_class.new(user, current_password: password).call!

    expect(user.reload).to be_withdrawn
    expect(user.sent_notifications).to contain_exactly(
      classroom_notice, moderation_notice, lifecycle_notice, announcement_notice, outgoing_private
    )
    expect(user.received_notifications).to contain_exactly(incoming_private)
    expect(Notification.exists?(own_notice.id)).to be(false)
    expect(user.group_memberships).to be_empty
    expect(lifecycle_notice.reload.notifiable).to eq(event)
    expect(moderation_notice.reload.notifiable).to eq(post.current_hide_action)
    expect(classroom_notice.reload.notifiable).to eq(classroom_action)
  end

  it "keeps a submitted opening notice when withdrawal removes the pending club and its event" do
    group = Group.create!(group_admin: user, name: "Pending club", application_purpose: "Read")
    event = group.lifecycle_events.create!(actor: user, event_type: :opening_requested, detail: "Read")
    notice = Notification.notify_once(recipient: other, actor: user, action: :group_opening_requested, notifiable: event)

    described_class.new(user, current_password: password).call!

    expect(Group.exists?(group.id)).to be(false)
    expect(notice.reload).to have_attributes(recipient: other, notifiable: nil)
  end

  it "clears the original email and user link from past invitations without changing their status or other members' invitations" do
    original_email = "leaving@example.com"
    canceled = RegistrationInvitation.new(email: original_email, invited_by: other)
    canceled.issue_token!
    canceled.save!
    canceled.cancel!

    used = RegistrationInvitation.new(email: original_email, invited_by: other)
    used.issue_token!
    used.save!
    used.update!(consumed_at: Time.current, user: user)

    expired_digest = RegistrationInvitation.digest(SecureRandom.hex(32))
    RegistrationInvitation.insert!({
      email: original_email, token_digest: expired_digest, expires_at: 1.day.ago,
      invited_by_id: other.id, created_at: 8.days.ago, updated_at: 8.days.ago
    })
    expired = RegistrationInvitation.find_by!(token_digest: expired_digest)

    unrelated = RegistrationInvitation.new(email: "other-invitation@example.com", invited_by: other)
    unrelated.issue_token!
    unrelated.save!
    used_at = used.reload.consumed_at
    canceled_at = canceled.reload.canceled_at
    expired_at = expired.expires_at

    described_class.new(user, current_password: password).call!

    expect(user.reload.email).not_to eq(original_email)
    { used => :used, canceled => :canceled, expired => :expired }.each do |invitation, status|
      invitation.reload
      expect(invitation.email).to eq("withdrawn-invitation-#{invitation.id}@users.invalid")
      expect(invitation.user_id).to be_nil
      expect(invitation.status).to eq(status)
    end
    expect(used.consumed_at).to eq(used_at)
    expect(canceled.canceled_at).to eq(canceled_at)
    expect(expired.expires_at).to eq(expired_at)
    expect(RegistrationInvitation.where(email: original_email)).to be_empty
    expect(unrelated.reload.email).to eq("other-invitation@example.com")
  end

  it "cancels a pending invitation if one still exists for the withdrawing email" do
    digest = RegistrationInvitation.digest(SecureRandom.hex(32))
    RegistrationInvitation.insert!({
      email: user.email, token_digest: digest, expires_at: 7.days.from_now,
      invited_by_id: other.id, created_at: Time.current, updated_at: Time.current
    })
    invitation = RegistrationInvitation.find_by!(token_digest: digest)

    described_class.new(user, current_password: password).call!

    expect(invitation.reload).to have_attributes(
      email: "withdrawn-invitation-#{invitation.id}@users.invalid", canceled_at: be_present
    )
    expect(invitation).not_to be_active
  end

  it "preserves an unlinked pending invitation at a legacy account's changed email address" do
    signup_email = "leaving@example.com"
    signup_invitation = RegistrationInvitation.new(email: signup_email, invited_by: other)
    signup_invitation.issue_token!
    signup_invitation.save!
    signup_invitation.update!(consumed_at: Time.current, user: user)

    pending_invitation = RegistrationInvitation.new(email: "pending-reader@example.com", invited_by: other)
    pending_invitation.issue_token!
    pending_invitation.save!
    user.update!(email: pending_invitation.email)

    described_class.new(user, current_password: password).call!

    expect(signup_invitation.reload).to have_attributes(email: signup_invitation.anonymized_email, user_id: nil)
    expect(pending_invitation.reload).to be_active
    expect(pending_invitation.email).to eq("pending-reader@example.com")
  end

  it "keeps a handle private and unavailable for reuse after withdrawal" do
    user.update!(handle: "leaving_reader")
    old_handle = user.handle

    described_class.new(user, current_password: password).call!

    expect(user.reload.handle).to eq(old_handle)
    expect(user.to_param).to eq(user.id.to_s)
    expect { User.find_by_public_param!(old_handle) }.to raise_error(ActiveRecord::RecordNotFound)
    expect(User.find_by_public_param!(user.id.to_s)).to eq(user)

    other.handle = old_handle
    expect(other).not_to be_valid
    expect(other.errors[:handle]).to be_present
    expect {
      User.transaction(requires_new: true) { other.update_columns(handle: old_handle.upcase) }
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "rejects an incorrect password, a second withdrawal, and a global admin without partial mutation" do
    expect { described_class.new(user, current_password: "wrong").call! }.to raise_error(described_class::InvalidPassword)
    expect(user.reload).not_to be_withdrawn

    described_class.new(user, current_password: password).call!
    expect { described_class.new(user, current_password: password).call! }.to raise_error(described_class::AlreadyWithdrawn)

    admin = User.create!(name: "Admin", email: "withdrawal-admin@example.com", password: password, password_confirmation: password, global_admin: true)
    expect { described_class.new(admin, current_password: password).call! }.to raise_error(described_class::GlobalAdmin)
    expect(admin.reload).not_to be_withdrawn
  end

  it "rejects withdrawal for a suspended user" do
    invitation = RegistrationInvitation.new(email: "leaving@example.com", invited_by: other)
    invitation.issue_token!
    invitation.save!
    invitation.update!(consumed_at: Time.current, user: user)
    user.update!(suspended_at: Time.current)

    expect { described_class.new(user, current_password: password).call! }.to raise_error(described_class::Suspended)
    expect(user.reload).not_to be_withdrawn
    expect(invitation.reload).to have_attributes(email: "leaving@example.com", user_id: user.id)
  end

  it "blocks an active group admin and succeeds after admin transfer" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Managed", group_type: :public_group)
    group.group_memberships.create!(user: other, status: :active)
    jjaek = user.jjaeks.create!(group: group, content: "Group history")

    expect { described_class.new(user, current_password: password).call! }.to raise_error(described_class::ActiveGroupAdmin)
    expect(user.reload).not_to be_withdrawn

    group.transfer_admin_to!(other, by: user)
    described_class.new(user, current_password: password).call!

    expect(group.reload.group_admin).to eq(other)
    expect(group.group_memberships.find_by(user: user)).to be_nil
    expect(group.group_memberships.find_by!(user: other)).to be_active
    expect(jjaek.reload.user).to eq(user)
  end

  it "preserves an inactive group, lifecycle history, and historical admin attribution" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Closed", group_type: :public_group)
    group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    event = group.lifecycle_events.create!(actor: user, event_type: :operations_closed, detail: "Finished")
    jjaek = user.jjaeks.create!(group: group, content: "Preserved group content")
    comment = other.comments.create!(jjaek: jjaek, content: "Preserved group comment")

    described_class.new(user, current_password: password).call!

    expect(group.reload).to be_inactive
    expect(group.group_admin).to eq(user.reload)
    expect(group.group_memberships.find_by(user: user)).to be_nil
    expect(group.lifecycle_events).to contain_exactly(event)
    expect(jjaek.reload.user).to eq(user)
    expect(comment.reload.jjaek).to eq(jjaek)
  end

  it "removes only a safe initial pending application" do
    empty_group = Group.create!(group_admin: user, name: "Empty pending", group_type: :public_group, application_purpose: "Apply")
    empty_group.lifecycle_events.create!(actor: user, event_type: :opening_requested, detail: "Apply")
    described_class.new(user, current_password: password).call!
    expect(Group.exists?(empty_group.id)).to be(false)
  end

  it "rolls back an initial pending application with unexpected content or membership" do
    content_user = User.create!(name: "Content group_admin", email: "withdrawal-content@example.com", password: password, password_confirmation: password)
    content_group = Group.create!(group_admin: content_user, name: "Pending content", group_type: :public_group, application_purpose: "Apply")
    content_jjaek = content_user.jjaeks.create!(group: content_group, content: "Unexpected")

    expect { described_class.new(content_user, current_password: password).call! }.to raise_error(described_class::PendingGroupHasContent)
    expect(content_user.reload).not_to be_withdrawn
    expect(content_group.reload).to be_persisted
    expect(content_jjaek.reload).to be_persisted

    membership_user = User.create!(name: "Membership group_admin", email: "withdrawal-membership-group_admin@example.com", password: password, password_confirmation: password)
    extra_member = User.create!(name: "Extra", email: "withdrawal-extra-member@example.com", password: password, password_confirmation: password)
    membership_group = Group.create!(group_admin: membership_user, name: "Pending membership", group_type: :public_group, application_purpose: "Apply")
    membership_group.group_memberships.create!(user: extra_member, status: :active)

    expect { described_class.new(membership_user, current_password: password).call! }.to raise_error(described_class::PendingGroupHasContent)
    expect(membership_user.reload).not_to be_withdrawn
    expect(membership_group.reload).to be_persisted
  end

  it "cancels a reactivation request while preserving its group, content, history, and historical admin" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Reactivation", group_type: :public_group)
    jjaek = user.jjaeks.create!(group: group, content: "Past operations")
    comment = other.comments.create!(jjaek: jjaek, content: "Past discussion")
    group.update!(lifecycle_status: :inactive, closure_reason: "Season ended", closed_at: Time.current)
    close_event = group.lifecycle_events.create!(actor: user, event_type: :operations_closed, detail: "Season ended")
    group.update!(lifecycle_status: :pending_approval)
    request_event = group.lifecycle_events.create!(actor: user, event_type: :reactivation_requested)

    described_class.new(user, current_password: password).call!

    expect(group.reload).to be_inactive
    expect(group.group_admin).to eq(user.reload)
    expect(group.group_memberships.find_by(user: user)).to be_nil
    expect(group.jjaeks).to contain_exactly(jjaek)
    expect(comment.reload.jjaek).to eq(jjaek)
    expect(group.lifecycle_events).to contain_exactly(close_event, request_event)
    expect(group.closed_at).to be_present
    expect(group.closure_reason).to eq("Season ended")
  end

  it "preserves a content-free reactivation request as an inactive historical group" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Empty reactivation", group_type: :public_group)
    group.update!(lifecycle_status: :inactive, closure_reason: "Paused", closed_at: Time.current)
    history = group.lifecycle_events.create!(actor: user, event_type: :operations_closed, detail: "Paused")
    group.update!(lifecycle_status: :pending_approval)
    request_event = group.lifecycle_events.create!(actor: user, event_type: :reactivation_requested)

    described_class.new(user, current_password: password).call!

    expect(group.reload).to be_inactive
    expect(group.group_memberships.find_by(user: user)).to be_nil
    expect(group.lifecycle_events).to contain_exactly(history, request_event)
  end
end
