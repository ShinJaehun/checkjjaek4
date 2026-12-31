require "rails_helper"

RSpec.describe AnnouncementNotificationJob, type: :job do
  include ActiveJob::TestHelper

  let(:author) { create_user("author") }
  let(:recipient) { create_user("recipient") }
  let(:announcement) { Announcement.create!(author:, title: "Notice", body: "Details") }

  def create_user(name)
    User.create!(name: name.capitalize, email: "announcement-job-#{name}@example.com", password: "password123!")
  end

  def notifications_for(record)
    Notification.announcement_published.where(notifiable: record)
  end

  it "captures active users when publishing and delivers each inbox item once across batches and retries" do
    recipient
    suspended = create_user("suspended")
    suspended.update!(suspended_at: Time.current)
    withdrawn = create_user("withdrawn")
    withdrawn.update!(withdrawn_at: Time.current)
    stub_const("AnnouncementNotificationJob::BATCH_SIZE", 1)

    notice = announcement
    expect { notice.publish! }.to have_enqueued_job(described_class).with(notice.id)
    expect(notifications_for(notice)).to be_empty
    published_at = announcement.reload.published_at
    create_user("joined-later")

    # One notification was already committed by a prior delivery attempt.
    existing = Notification.create!(
      action: :announcement_published, notifiable: announcement, recipient:, actor: author, read_at: Time.current
    )
    described_class.perform_now(announcement.id)
    expect(notifications_for(announcement).pluck(:recipient_id)).to contain_exactly(author.id, recipient.id)
    expect(announcement.announcement_deliveries).to be_empty
    expect(existing.reload.read_at).to be_present

    announcement.update!(body: "Edited details")
    announcement.withdraw!
    expect(announcement.publish!).to be_nil
    described_class.perform_now
    described_class.perform_now(announcement.id)
    expect(announcement.reload).to have_attributes(published_at:, status: :withdrawn)
    expect(notifications_for(announcement).count).to eq(2)
  end

  it "takes the club membership snapshot and keeps it when membership changes before delivery" do
    club = Group.create!(name: "Private club", group_admin: author, lifecycle_status: :active, group_type: :private_group)
    membership = club.group_memberships.create!(user: recipient, status: :active)
    pending = club.group_memberships.create!(user: create_user("pending"), status: :pending)
    suspended = create_user("club-account-suspended")
    club.group_memberships.create!(user: suspended, status: :active)
    suspended.update!(suspended_at: Time.current)
    club_announcement = Announcement.create!(author:, group: club, title: "Club notice", body: "Details")

    club_announcement.publish!
    membership.destroy!
    pending.update!(status: :active)
    described_class.perform_now

    expect(notifications_for(club_announcement).pluck(:recipient_id)).to contain_exactly(author.id, recipient.id, suspended.id)
  end

  it "skips a snapshotted recipient who withdraws before the batch runs" do
    recipient
    announcement.publish!
    expect(announcement.announcement_deliveries.pluck(:recipient_id)).to include(recipient.id)

    Users::WithdrawAccount.new(recipient, current_password: "password123!").call!
    described_class.perform_now(announcement.id)

    expect(notifications_for(announcement).pluck(:recipient_id)).to eq([ author.id ])
    expect(announcement.announcement_deliveries).to be_empty
  end

  it "prevents a stale draft from replacing the first publication time" do
    stale_draft = Announcement.find(announcement.id)
    announcement.publish!
    first_publication = announcement.reload.published_at

    expect do
      stale_draft.update!(published_at: 1.minute.from_now)
    end.to raise_error(ActiveRecord::StaleObjectError)
    expect(announcement.reload.published_at).to eq(first_publication)
    expect(announcement.announcement_deliveries.pluck(:recipient_id)).to eq([ author.id ])
  end

  it "rolls back the audience and publication together" do
    announcement
    expect do
      Announcement.transaction(requires_new: true) do
        announcement.publish!
        raise ActiveRecord::Rollback
      end
    end.not_to change(AnnouncementDelivery, :count)

    described_class.perform_now
    expect(announcement.reload).to be_draft
    expect(notifications_for(announcement)).to be_empty
  end
end
