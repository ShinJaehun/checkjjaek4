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
    expect(entries.select { |entry| entry[:highlighted] }).to eq([ entries.first ])
    expect(Nokogiri::HTML.fragment(entries.first.fetch(:time)).at_css("time")["datetime"]).to eq(timestamp.iso8601)
  end

  it "preserves a platform reason and includes its internal note only in an authorized display context" do
    action = ModerationAction.new(action_type: :restore_group_operation, created_at: Time.current,
                                  public_reason: "Review complete", internal_note: "Internal review")

    public_entry = helper.group_platform_history_entry(action, show_internal_notes: false)
    expect(public_entry).not_to have_key(:badge)
    expect(public_entry.fetch(:details).pluck(:text)).to eq([ "Review complete" ])
    expect(helper.group_platform_history_entry(action, show_internal_notes: true).fetch(:details).pluck(:text)).to eq([ "Review complete", "Internal review" ])
  end

  it "uses action-only titles for both types of closure and for historical reactivation" do
    actor = User.new(name: "Recorded actor")
    timestamp = Time.zone.local(2026, 1, 1, 12)
    events = %i[operations_closed operations_closed_by_admin operations_reactivated].map.with_index(1) do |event_type, id|
      GroupLifecycleEvent.new(id:, event_type:, actor:, created_at: timestamp)
    end

    entries = helper.group_operation_history_entries(lifecycle_events: events, operation_actions: [], show_internal_notes: false)

    expect(entries.pluck(:title)).to eq([ "재운영", "운영 종료", "운영 종료" ])
    expect(entries.pluck(:actor_role)).to eq([ :global_admin, :global_admin, :group_admin ])
    expect(entries.none? { |entry| entry[:highlighted] }).to be true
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

  it "classifies every classroom event by action and preserves the roles of direct actors" do
    teacher = User.create!(name: "Former teacher", email: "history-former-teacher@example.com", password: "password123!", teacher: true)
    former_admin = User.create!(name: "Former admin", email: "history-former-admin@example.com", password: "password123!")
    classroom = Classroom.create!(teacher:, name: "Action history")
    teacher.update!(teacher: false)
    cases = [
      [ :opening_requested, teacher, nil, :lead_teacher, false ],
      [ :opening_approved, former_admin, nil, :global_admin, false ],
      [ :opening_rejected, former_admin, nil, :global_admin, false ],
      [ :opening_cancelled, teacher, nil, :lead_teacher, false ],
      [ :operation_suspended, former_admin, nil, :global_admin, true ],
      [ :operation_restored, former_admin, nil, :global_admin, true ],
      [ :operations_closed, teacher, nil, :lead_teacher, false ],
      [ :operation_suspended, former_admin, "teacher_registration_revoked", nil, true ],
      [ :operation_suspended, former_admin, "account_suspended", nil, true ],
      [ :opening_cancelled, former_admin, "teacher_registration_revoked", nil, false ],
      [ :opening_cancelled, teacher, "account_withdrawn", nil, false ],
      [ :automatically_closed, nil, "annual_closure", nil, false ]
    ]
    timestamp = Time.zone.local(2026, 1, 1, 12)
    cases.each do |event_type, actor, cause, _role, _highlighted|
      classroom.lifecycle_events.create!(teacher:, actor:, event_type:, cause:, detail: "Recorded detail", created_at: timestamp)
    end

    entries = helper.classroom_operation_history_entries(classroom, admin_view: true, show_application_description: false)

    expect(entries.map { |entry| [ entry.fetch(:data).fetch(:classroom_event), entry[:actor_role], entry.fetch(:highlighted) ] }).to eq(
      cases.reverse.map { |event_type, _actor, _cause, role, highlighted| [ event_type.to_s, role, highlighted ] }
    )
    expect(entries.first.fetch(:actor)).to eq(I18n.t("classrooms.history.system"))
  end

  it "renders translated classroom lifecycle titles including transfers and labels automatic causes separately" do
    teacher = User.create!(name: "History teacher", email: "translated-history@example.com", password: "password123!", teacher: true)
    classroom = Classroom.create!(teacher:, name: "Translated history", lifecycle_status: :active, approved_at: Time.current)
    lifecycle_actions = %i[opening_requested opening_approved opening_rejected opening_cancelled
                           operation_suspended operation_restored operations_closed automatically_closed]
    lifecycle_actions.each do |event_type|
      annual_closure = event_type == :automatically_closed
      classroom.lifecycle_events.create!(teacher:, actor: (teacher unless annual_closure), event_type:,
                                         detail: "Recorded detail", cause: ("annual_closure" if annual_closure))
    end
    replacement = User.create!(name: "Replacement", email: "translated-history-replacement@example.com", password: "password123!", teacher: true)
    outcomes = [
      [ :teacher_transfer_rejected, :rejected, replacement, nil ],
      [ :teacher_transfer_cancelled, :cancelled, teacher, nil ],
      [ :teacher_transfer_auto_cancelled, :cancelled, nil, "classroom_closed" ]
    ]
    outcomes.each do |event_type, status, actor, cancellation_reason|
      processed_request = classroom.transfer_requests.create!(requester: teacher, previous_teacher: teacher,
        target_teacher: replacement, teacher_assignment_version: 1, authority: :classroom)
      processed_request.update!(status:, processed_by: actor, processed_at: Time.current, cancellation_reason:)
      classroom.lifecycle_events.create!(teacher:, actor:, event_type:, transfer_request: processed_request, classroom_name: classroom.name)
    end
    request = Classrooms::RequestTransfer.new(classroom, actor: teacher, target_teacher: replacement,
      expected_teacher_id: teacher.id, expected_teacher_assignment_version: 1).call!
    Classrooms::Transfer.new(request, actor: replacement).call!
    classroom.lifecycle_events.create!(teacher: replacement, actor: replacement, event_type: :operation_restoration_requested,
      suspension_event: classroom.lifecycle_events.operation_suspended.sole, classroom_name: classroom.name)
    expected_titles = {
      ko: [ "개설 신청", "개설 승인", "개설 신청 거절", "개설 신청 취소", "운영 정지", "운영 복구", "운영 종료", "운영 종료",
            "교실 인계 거절", "교실 인계 수동 취소", "교실 인계 자동 취소", "교실 인계 요청", "교실 인계", "교실 운영 복구 요청" ],
      en: [ "Opening requested", "Opening approved", "Opening rejected", "Opening cancelled",
            "Operation suspended", "Operation restored", "Operations closed", "Operations closed",
            "Classroom transfer declined", "Classroom transfer cancelled by requester", "Classroom transfer automatically cancelled",
            "Classroom transfer requested", "Classroom transferred", "Request to restore classroom operations" ]
    }
    expected_cause = { ko: { label: "발생 원인", text: "정기 교실 운영 종료" }, en: { label: "Cause", text: "Annual classroom closure" } }

    expected_titles.each do |locale, titles|
      I18n.with_locale(locale) do
        entries = helper.classroom_operation_history_entries(classroom, admin_view: true, show_application_description: false)
        expect(entries.reverse.pluck(:title)).to eq(titles)
        by_event = entries.index_by { |entry| entry.fetch(:data).fetch(:classroom_event) }
        expect(by_event.keys).to match_array(ClassroomLifecycleEvent.event_types.keys)
        expect(by_event.fetch("automatically_closed").fetch(:details)).to eq([ expected_cause.fetch(locale) ])
        requested = by_event.fetch("teacher_transfer_requested")
        expect(requested[:actor_role]).to eq(:lead_teacher)
        expect(requested[:details]).to eq([ { key: "target_teacher", label: I18n.t("classrooms.transfer.target"), text: replacement.name } ])
        transfer = by_event.fetch("teacher_transferred")
        expect(transfer[:actor_role]).to eq(:lead_teacher)
        expect(transfer[:details].pluck(:label)).to eq([ I18n.t("classrooms.history.previous_teacher"), I18n.t("classrooms.history.new_teacher") ])
        expect(transfer[:details].pluck(:text)).to eq([ teacher.name, replacement.name ])
      end
    end

    auto_cancelled = classroom.lifecycle_events.teacher_transfer_auto_cancelled.sole
    auto_cancelled.transfer_request.cancellation_reason = "unrecognised_internal_reason"
    entry = helper.classroom_operation_history_entry(auto_cancelled, admin_view: true)
    expect(entry.fetch(:details).pluck(:key)).to eq(%w[requester target_teacher])
  end
end
