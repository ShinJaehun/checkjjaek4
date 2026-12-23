require "rails_helper"

RSpec.describe Notifications::ClassroomLifecycleNotifier do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-notifier-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-notifier-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together") }

  before do
    @commit_callbacks = []
    allow(ActiveRecord).to receive(:after_all_transactions_commit) { |&callback| @commit_callbacks << callback }
  end

  it "delivers the approval result after commit and records the actual actor" do
    event = classroom.lifecycle_events.create!(teacher:, actor: admin, event_type: :opening_approved)
    described_class.schedule(event:)
    expect(Notification.where(notifiable: event)).to be_empty

    @commit_callbacks.shift.call
    expect(Notification.where(notifiable: event).sole).to have_attributes(
      action: "classroom_opening_approved", recipient: teacher, actor: admin
    )
  end

  it "delivers one system notification for an automatic closure without fabricating an actor" do
    event = classroom.lifecycle_events.create!(
      teacher:, event_type: :automatically_closed, cause: "annual_closure", detail: "annual_closure"
    )
    2.times { described_class.schedule(event:) }
    expect(Notification.where(notifiable: event)).to be_empty
    @commit_callbacks.each(&:call)

    expect(Notification.where(notifiable: event).sole).to have_attributes(
      action: "classroom_automatically_closed", recipient: teacher, actor: nil
    )
  end

  it "does not deliver a delayed notification after its recipient withdraws" do
    event = classroom.lifecycle_events.create!(teacher:, actor: admin, event_type: :opening_rejected, detail: "Declined")
    described_class.schedule(event:)
    teacher.update!(withdrawn_at: Time.current)
    @commit_callbacks.shift.call

    expect(Notification.where(notifiable: event)).to be_empty
  end
end
