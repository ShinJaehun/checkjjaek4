require "rails_helper"

RSpec.describe OperationHistoryHelper, type: :helper do
  it "breaks timestamp ties by ID across group audit tables and keeps approval names distinct" do
    actor = User.new(name: "Recorded approver", global_admin: false)
    timestamp = Time.zone.local(2026, 1, 1, 12)
    approval = GroupLifecycleEvent.new(id: 20, event_type: :opening_approved, actor:, created_at: timestamp)
    reapproval = GroupLifecycleEvent.new(id: 30, event_type: :reactivation_approved, actor:, created_at: timestamp)
    suspension = ModerationAction.new(id: 10, action_type: :suspend_group_operation, actor:, created_at: timestamp, public_reason: "other")

    entries = helper.group_operation_history_entries(lifecycle_events: [ reapproval, approval ], operation_actions: [ suspension ],
                                                     show_internal_notes: false, chronological: true)

    expect(entries.pluck(:title)).to eq([ "운영 정지", "개설 승인", "재운영 승인" ])
    expect(entries.pluck(:actor)).to eq([ "시스템 관리자 Recorded approver" ] * 3)
    expect(Nokogiri::HTML.fragment(entries.first.fetch(:time)).at_css("time")["datetime"]).to eq(timestamp.iso8601)
  end

  it "preserves a platform reason and includes its internal note only in an authorized display context" do
    action = ModerationAction.new(action_type: :restore_group_operation, created_at: Time.current,
                                  public_reason: "Review complete", internal_note: "Internal review")

    expect(helper.group_platform_history_entry(action, show_internal_notes: false).fetch(:details).pluck(:text)).to eq([ "Review complete" ])
    expect(helper.group_platform_history_entry(action, show_internal_notes: true).fetch(:details).pluck(:text)).to eq([ "Review complete", "Internal review" ])
  end

  it "uses ascending classroom event IDs at the same timestamp and keeps the actor ID out of the label" do
    teacher = User.create!(name: "History teacher", email: "operation-history-teacher@example.com", password: "password123!", teacher: true)
    admin = User.create!(name: "History admin", email: "operation-history-admin@example.com", password: "password123!", global_admin: true)
    classroom = Classroom.create!(teacher:, name: "History classroom")
    timestamp = Time.zone.local(2026, 1, 1, 12)
    classroom.lifecycle_events.create!(teacher:, actor: teacher, event_type: :opening_requested, created_at: timestamp, detail: "Original introduction")
    approval = classroom.lifecycle_events.create!(teacher:, actor: admin, event_type: :opening_approved, created_at: timestamp)

    entries = helper.classroom_operation_history_entries(classroom, admin_view: true, show_application_description: true, chronological: true)

    expect(entries.pluck(:title)).to eq([ "개설 신청", "개설 승인" ])
    expect(entries.first.fetch(:details).pluck(:text)).to eq([ "Original introduction" ])
    actor_link = Nokogiri::HTML.fragment(entries.last.fetch(:actor)).at_css("a")
    expect(actor_link.text).to eq("시스템 관리자 #{admin.name}")
    expect(approval.reload.actor_id).to eq(admin.id)
  end
end
