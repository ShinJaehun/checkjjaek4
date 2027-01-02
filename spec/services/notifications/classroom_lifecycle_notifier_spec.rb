require "rails_helper"

RSpec.describe Notifications::ClassroomLifecycleNotifier do
  let(:teacher) { User.create!(name: "Teacher", email: "classroom-notifier-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "classroom-notifier-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", description: "Read together") }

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

  it "skips a suspended administrator and rechecks eligibility when restoration notice delivery is delayed" do
    suspension = classroom.lifecycle_events.create!(teacher:, actor: admin, event_type: :operation_suspended, detail: "Review")
    event = classroom.lifecycle_events.create!(teacher:, actor: teacher, event_type: :operation_restoration_requested,
      suspension_event: suspension, classroom_name: classroom.name)

    admin.update_column(:suspended_at, Time.current)
    described_class.schedule(event:)
    expect(@commit_callbacks).to be_empty

    admin.update_column(:suspended_at, nil)
    described_class.schedule(event:)
    admin.update_column(:global_admin, false)
    @commit_callbacks.fetch(0).call
    expect(Notification.where(notifiable: event)).to be_empty
  end
end
