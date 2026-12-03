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
      "announcement_published" => 37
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

  it "broadcasts the unread badge only to the recipient after creation" do
    expect(Turbo::StreamsChannel).to receive(:broadcast_update_to).with(
      recipient, :notifications,
      target: "notification-badge-container",
      partial: "shared/notification_badge",
      locals: { unread_count: 1 }
    ).once

    described_class.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek)
  end

  it "does not broadcast again for a duplicate notification" do
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to)

    2.times { described_class.notify_once(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek) }

    expect(described_class.where(recipient:).count).to eq(1)
    expect(Turbo::StreamsChannel).to have_received(:broadcast_update_to).once
  end

  it "keeps notification creation successful when the badge broadcast fails" do
    allow(Turbo::StreamsChannel).to receive(:broadcast_update_to).and_raise("Cable unavailable")

    expect {
      described_class.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: jjaek)
    }.to change(described_class, :count).by(1)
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
