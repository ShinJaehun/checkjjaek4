require "rails_helper"

RSpec.describe OperationHistoryHelper, type: :helper do
  it "breaks timestamp ties by source and descending ID and records the actor role separately" do
    actor = User.new(name: "Recorded approver", global_admin: false)
    timestamp = Time.zone.local(2026, 1, 1, 12)
    approval = GroupLifecycleEvent.new(id: 20, event_type: :opening_approved, actor:, created_at: timestamp)
    reapproval = GroupLifecycleEvent.new(id: 30, event_type: :reactivation_approved, actor:, created_at: timestamp)
    suspension = ModerationAction.new(id: 10, action_type: :suspend_group_operation, actor:, created_at: timestamp, public_reason: "other")

    entries = helper.group_operation_history_entries(lifecycle_events: [ reapproval, approval ], operation_actions: [ suspension ],
                                                     show_internal_notes: false)

    expect(entries.pluck(:title)).to eq([ "운영 정지", "재운영 승인", "개설 승인" ])
    expect(entries.pluck(:actor)).to eq([ "Recorded approver" ] * 3)
    expect(entries.pluck(:actor_role)).to eq([ :global_admin ] * 3)
    expect(Nokogiri::HTML.fragment(entries.first.fetch(:time)).at_css("time")["datetime"]).to eq(timestamp.iso8601)
  end

  it "preserves a platform reason and includes its internal note only in an authorized display context" do
    action = ModerationAction.new(action_type: :restore_group_operation, created_at: Time.current,
                                  public_reason: "Review complete", internal_note: "Internal review")

    expect(helper.group_platform_history_entry(action, show_internal_notes: false).fetch(:details).pluck(:text)).to eq([ "Review complete" ])
    expect(helper.group_platform_history_entry(action, show_internal_notes: true).fetch(:details).pluck(:text)).to eq([ "Review complete", "Internal review" ])
  end

  it "uses descending classroom event IDs at the same timestamp and records the actor role separately" do
    teacher = User.create!(name: "History teacher", email: "operation-history-teacher@example.com", password: "password123!", teacher: true)
    admin = User.create!(name: "History admin", email: "operation-history-admin@example.com", password: "password123!", global_admin: true)
    classroom = Classroom.create!(teacher:, name: "History classroom")
    timestamp = Time.zone.local(2026, 1, 1, 12)
    classroom.lifecycle_events.create!(teacher:, actor: teacher, event_type: :opening_requested, created_at: timestamp, detail: "Original introduction")
    approval = classroom.lifecycle_events.create!(teacher:, actor: admin, event_type: :opening_approved, created_at: timestamp)

    entries = helper.classroom_operation_history_entries(classroom, admin_view: true, show_application_description: true)

    expect(entries.pluck(:title)).to eq([ "개설 승인", "개설 신청" ])
    expect(entries.pluck(:actor_role)).to eq([ :global_admin, :lead_teacher ])
    expect(entries.last.fetch(:details).pluck(:text)).to eq([ "Original introduction" ])
    actor_link = Nokogiri::HTML.fragment(entries.first.fetch(:actor)).at_css("a")
    expect(actor_link.text).to eq(admin.name)
    expect(approval.reload.actor_id).to eq(admin.id)
  end

  it "labels direct classroom actions and omits roles on automatic actions with the same event types" do
    teacher = User.create!(name: "Former teacher", email: "history-former-teacher@example.com", password: "password123!", teacher: true)
    former_admin = User.create!(name: "Former admin", email: "history-former-admin@example.com", password: "password123!")
    classroom = Classroom.create!(teacher:, name: "Action history")
    teacher.update!(teacher: false)
    cases = [
      [ :opening_rejected, former_admin, nil, :global_admin ],
      [ :operation_suspended, former_admin, nil, :global_admin ],
      [ :operation_restored, former_admin, nil, :global_admin ],
      [ :opening_cancelled, teacher, nil, :lead_teacher ],
      [ :operations_closed, teacher, nil, :lead_teacher ],
      [ :operation_suspended, former_admin, "teacher_registration_revoked", nil ],
      [ :operation_suspended, former_admin, "account_suspended", nil ],
      [ :opening_cancelled, former_admin, "teacher_registration_revoked", nil ],
      [ :opening_cancelled, teacher, "account_withdrawn", nil ],
      [ :automatically_closed, nil, "annual_closure", nil ]
    ]
    timestamp = Time.zone.local(2026, 1, 1, 12)
    cases.each do |event_type, actor, cause, _role|
      classroom.lifecycle_events.create!(teacher:, actor:, event_type:, cause:, detail: "Recorded detail", created_at: timestamp)
    end

    entries = helper.classroom_operation_history_entries(classroom, admin_view: true, show_application_description: false)

    expect(entries.map { |entry| [ entry.fetch(:data).fetch(:classroom_event), entry[:actor_role] ] }).to eq(
      cases.reverse.map { |event_type, _actor, _cause, role| [ event_type.to_s, role ] }
    )
    expect(entries.first.fetch(:actor)).to eq(I18n.t("classrooms.history.system"))
  end
end
