require "rails_helper"

RSpec.describe "Classroom transfers", type: :request do
  let(:teacher) { create_user("Current Reader", "current_reader", teacher: true) }
  let(:replacement) { create_user("Next Reader", "next_reader", teacher: true) }
  let(:admin) { create_user("Platform Operator", "platform_operator", global_admin: true) }
  let(:classroom) { create_classroom(teacher) }

  def create_user(name, handle, **attributes)
    User.create!(name:, handle:, email: "classroom-transfer-#{handle}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher, **attributes)
    Classroom.create!({ teacher:, name: "Reading classroom", approved_at: Time.current, lifecycle_status: :active }.merge(attributes))
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def confirmation_fields(path)
    form = page.at_css("form[action='#{path}']")
    expect(form).to be_present
    fields = %w[target_teacher_id expected_teacher_id expected_teacher_assignment_version]
    fields << "expected_suspension_event_id" if form.at_css("input[name='expected_suspension_event_id']")
    fields.to_h do |field|
      [ field, form.at_css("input[name='#{field}']")["value"] ]
    end
  end

  def expected_fields(target = replacement, room: classroom)
    fields = { "target_teacher_id" => target.id.to_s, "expected_teacher_id" => room.teacher_id.to_s,
      "expected_teacher_assignment_version" => room.teacher_assignment_version.to_s }
    if (suspension = room.current_suspension_event)
      fields["expected_suspension_event_id"] = suspension.id.to_s
    end
    fields
  end

  it "shows the transfer entry only to the authorized actor for the classroom state" do
    pending = create_classroom(teacher, lifecycle_status: :pending_approval)
    sign_in teacher
    get edit_classroom_path(classroom)
    transfer_link = page.at_css("a[href='#{new_classroom_transfer_path(classroom)}']")
    expect(transfer_link.text).to eq(I18n.t("classrooms.actions.transfer"))
    expect(transfer_link["class"]).to include("ui-button-danger")
    expect(transfer_link["data-confirm-navigation-message-value"]).to eq(I18n.t("classrooms.transfer.teacher_confirmation"))
    expect(page.css("#classroom-information-settings, #classroom_history, #classroom-transfer-settings, #classroom-close-settings").map { |node| node["id"] })
      .to eq(%w[classroom-information-settings classroom_history classroom-transfer-settings classroom-close-settings])
    get edit_classroom_path(pending)
    expect(page.at_css("a[href='#{new_classroom_transfer_path(pending)}']")).to be_nil

    sign_in admin
    get admin_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")).to be_nil
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get admin_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")["class"]).to include("ui-button-danger")
    expect(page.at_css("a[href='#{new_admin_classroom_operation_restoration_path(classroom)}']")["class"]).to include("ui-button-warning")
    operations = page.at_css("#classroom_operation_moderation")
    expect(operations.at_css("[data-field='operation-current-status']").text.strip).to eq(I18n.t("classrooms.statuses.suspended"))
    expect(operations.text).to include(I18n.t("classrooms.admin.restore_description"), I18n.t("classrooms.admin.transfer_description"))
    expect(operations.text).not_to include(I18n.t("classrooms.admin.restore_cancels_transfer"))

    sign_in teacher
    get edit_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_classroom_transfer_path(classroom)}']")).to be_nil
  end

  it "searches exact email without putting it in result markup, then selects by ID alone" do
    TeacherQualificationChange.create!(user: replacement, actor: admin, action: :grant, created_at: Time.zone.local(2026, 10, 15))
    sign_in teacher

    post search_classroom_transfer_path(classroom), params: { q: replacement.email.upcase }
    expect(response).to have_http_status(:ok)
    candidate = page.at_css("[data-transfer-candidate]")
    expect(candidate.text).to eq(I18n.t("classrooms.transfer.select"))
    expect(candidate["href"]).to eq(new_classroom_transfer_path(classroom, target_teacher_id: replacement.id))
    expect(response.body.downcase).not_to include(replacement.email.downcase, CGI.escape(replacement.email).downcase)
    row = candidate.ancestors("li").first
    profile_link = row.at_css("a[target='_blank'][href='#{user_path(replacement)}']")
    expect(profile_link.text.strip).to eq(I18n.t("classrooms.transfer.view_profile"))
    expect(profile_link.at_css("svg[data-icon='external-link']")).to be_present
    expect(row.at_css("[data-role-badge='teacher']")).to be_present
    expect(row.text).to include(replacement.name, I18n.t("admin.users.statuses.active"))
    joined = I18n.t("classrooms.transfer.joined_on", date: I18n.l(replacement.created_at.to_date, format: :classroom_transfer_candidate))
    registered = I18n.t("classrooms.transfer.registered_on", date: I18n.l(Date.new(2026, 10, 15), format: :classroom_transfer_candidate))
    expect(row.text).to include("#{joined} · #{registered}")
    expect { get candidate["href"] }.not_to change(ClassroomTransferRequest, :count)
    expect(confirmation_fields(classroom_transfer_path(classroom))).to eq(expected_fields)
    expect(response.body).not_to include(replacement.email)

    post search_classroom_transfer_path(classroom), params: { q: replacement.email.delete_suffix(".com") }
    expect(page.css("[data-transfer-candidate]")).to be_empty
    expect(response.body).not_to include(replacement.email.delete_suffix(".com"))
    post search_classroom_transfer_path(classroom), params: { q: user_url(replacement) }
    expect(page.at_css("[data-transfer-candidate]").ancestors("li").first.text).to include(replacement.name)

    classroom.suspend_operation!(actor: admin, reason: "Review")
    sign_in admin
    post search_admin_classroom_transfer_path(classroom), params: { q: replacement.email }
    expect(page.at_css("[data-transfer-candidate]")["href"]).to eq(new_admin_classroom_transfer_path(classroom, target_teacher_id: replacement.id))
    expect(response.body).not_to include(replacement.email)
  end

  it "searches by nickname and handle and confirms only eligible teachers with an available slot" do
    eligible = replacement
    full = create_user("Full Reader", "full_reader", teacher: true)
    suspended = create_user("Suspended Reader", "suspended_reader", teacher: true, suspended_at: Time.current)
    withdrawn = create_user("Withdrawn Reader", "withdrawn_reader", teacher: true, withdrawn_at: Time.current)
    member = create_user("Member Reader", "member_reader")
    create_classroom(full, lifecycle_status: :pending_approval)
    create_classroom(full, operation_suspended_at: Time.current, operation_suspension_reason: "Review")
    create_classroom(full)
    create_classroom(eligible, lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    sign_in teacher

    get new_classroom_transfer_path(classroom), params: { q: "Reader" }
    expect(response).to have_http_status(:ok)
    cards = page.css("[data-transfer-candidate]").map { |link| link.ancestors("li").first }
    expect(cards.map { |card| card.at_css("span.block").text }).to eq([ eligible.name ])
    expect(cards.first.text).to include("@next_reader")
    expect(cards.first.at_css("img")).to be_present
    expect(response.body).not_to include(eligible.email)

    get new_classroom_transfer_path(classroom), params: { q: "@NEXT_READER" }
    expect(response).to have_http_status(:ok)
    expect(page.css("[data-transfer-candidate]").size).to eq(1)
    get page.at_css("[data-transfer-candidate]")["href"]
    expect(confirmation_fields(classroom_transfer_path(classroom))).to eq(expected_fields)

    [ teacher, full, suspended, withdrawn, member, admin ].each do |ineligible|
      get new_classroom_transfer_path(classroom), params: { target_teacher_id: ineligible.id }
      expect(page.at_css("form[action='#{classroom_transfer_path(classroom)}']")).to be_nil
      expect(page.text).to include(I18n.t("classrooms.transfer.target_unavailable"))
    end
  end

  it "creates a pending request and notifies the target from the teacher confirmation" do
    sign_in teacher
    get new_classroom_transfer_path(classroom), params: { target_teacher_id: replacement.id }
    expect(page.text).to include(I18n.t("classrooms.transfer.teacher_confirmation"),
      I18n.t("classrooms.transfer.private_conversations"), I18n.t("classrooms.transfer.preserved_data"), I18n.t("classrooms.transfer.preserved_status"))
    fields = confirmation_fields(classroom_transfer_path(classroom))

    expect {
      post classroom_transfer_path(classroom), params: fields.merge(status: :accepted, processed_by_id: replacement.id)
    }.to change(Notification, :count).by(1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(flash[:notice]).to eq(I18n.t("classrooms.transfer.requested"))
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    transfer_request = classroom.transfer_requests.sole
    expect(transfer_request).to have_attributes(status: "pending", requester: teacher, target_teacher: replacement, processed_by: nil)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
    expect(Notification.where(notifiable: classroom.lifecycle_events.teacher_transfer_requested.sole).sole).to have_attributes(
      action: "classroom_transfer_requested", recipient: replacement, actor: teacher
    )
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    request_event = page.at_css("[data-classroom-event='teacher_transfer_requested']")
    expect(request_event.at_css("h3").text).to eq(I18n.t("classrooms.events.teacher_transfer_requested"))
    expect(request_event.at_css("[data-history-actor]").text).to include(teacher.name)
    expect(request_event.at_css("[data-history-detail='target_teacher']").text).to include(replacement.name)
    expect(page.at_css("#classroom-transfer-settings form[action='#{cancel_classroom_transfer_request_path(transfer_request)}']")).to be_present
    expect(page.at_css("a[href='#{new_classroom_transfer_path(classroom)}']")).to be_nil
    get new_classroom_transfer_path(classroom)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect { post classroom_transfer_path(classroom), params: fields }.not_to change(ClassroomTransferRequest, :count)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.pending_request"))

    Classrooms::Transfer.new(transfer_request, actor: replacement).call!
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    get edit_classroom_path(classroom)
    expect(page.css("[data-classroom-event='teacher_transfer_requested']").size).to eq(1)
    event = page.at_css("[data-classroom-event='teacher_transferred']")
    expect(event.at_css("[data-history-detail='previous_teacher']").text.strip).to include(teacher.name)
    expect(event.at_css("[data-history-detail='new_teacher']").text.strip).to include(replacement.name)
    expect(event.at_css("[data-history-actor]").text).to include(teacher.name)
    expect(event.at_css("[data-role-badge='lead_teacher']")).to be_present
    expect(event.at_css("time")["datetime"]).to eq(classroom.lifecycle_events.teacher_transferred.sole.created_at.iso8601)
  end

  it "keeps the administrator route and query when paging through search results" do
    21.times { |index| create_user("Candidate #{index}", "candidate_#{index}", teacher: true) }
    classroom.suspend_operation!(actor: admin, reason: "Review")
    sign_in admin

    get new_admin_classroom_transfer_path(classroom), params: { q: "Candidate" }
    expect(page.css("[data-transfer-candidate]").size).to eq(20)
    pagination = page.at_css("nav[aria-label='#{I18n.t('pagination.navigation')}']")
    next_path = new_admin_classroom_transfer_path(classroom, q: "Candidate", page: 2)
    expect(pagination.at_css("a[href='#{next_path}']")).to be_present

    get next_path
    expect(response).to have_http_status(:ok)
    expect(page.css("[data-transfer-candidate]").size).to eq(1)
  end

  it "returns the administrator to the still-suspended classroom and shows the recorded platform authority" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    sign_in admin
    get new_admin_classroom_transfer_path(classroom), params: { q: replacement.handle }
    get page.at_css("[data-transfer-candidate]")["href"]
    expect(page.text).to include(I18n.t("classrooms.transfer.admin_confirmation"))
    fields = confirmation_fields(admin_classroom_transfer_path(classroom))
    expect(fields).to eq(expected_fields)

    expect(page.at_css("input[name='restore_on_acceptance'][value='0'][checked]")).to be_present
    expect(page.at_css("input[name='restore_on_acceptance'][value='1']")).to be_present
    post admin_classroom_transfer_path(classroom), params: fields.merge(restore_on_acceptance: "0")
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.reload).to be_operation_suspended
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    transfer_request = classroom.transfer_requests.sole
    expect(transfer_request).to have_attributes(status: "pending", requester: admin, authority: "platform", restore_on_acceptance: false)
    follow_redirect!
    operations = page.at_css("#classroom_operation_moderation")
    expect(operations.text).to include(I18n.t("classrooms.transfer.keep_suspension"), I18n.t("classrooms.transfer_requests.suspension_preserved"))

    Classrooms::Transfer.new(transfer_request, actor: replacement).call!
    expect(classroom.reload).to have_attributes(teacher: replacement, teacher_assignment_version: 2)
    get admin_classroom_path(classroom)
    event = page.at_css("[data-classroom-event='teacher_transferred']")
    expect(event.at_css("[data-history-actor]").text).to include(admin.name)
    expect(event.at_css("[data-role-badge='global_admin']")).to be_present
    expect(event.text).to include(teacher.name, replacement.name)
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")).to be_nil
    expect(page.at_css("a[href='#{new_admin_classroom_operation_restoration_path(classroom)}']")).to be_present

    get new_admin_classroom_transfer_path(classroom)
    expect(response).to redirect_to(root_path)
    post search_admin_classroom_transfer_path(classroom), params: { q: teacher.handle }
    expect(response).to redirect_to(root_path)
    expect do
      post admin_classroom_transfer_path(classroom), params: expected_fields(teacher)
    end.not_to change(ClassroomTransferRequest, :count)
    expect(response).to redirect_to(root_path)
  end

  it "rejects a confirmation from a previous suspension even when the teacher and assignment have not changed" do
    classroom.suspend_operation!(actor: admin, reason: "First review")
    sign_in admin
    get new_admin_classroom_transfer_path(classroom, target_teacher_id: replacement.id)
    fields = confirmation_fields(admin_classroom_transfer_path(classroom))

    classroom.restore_operation!(actor: admin, reason: "Reviewed")
    latest_suspension = classroom.suspend_operation!(actor: admin, reason: "Second review")
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(fields.fetch("expected_suspension_event_id")).not_to eq(latest_suspension.id.to_s)

    expect do
      post admin_classroom_transfer_path(classroom), params: fields
    end.not_to change(ClassroomTransferRequest, :count)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.stale"))

    expect do
      post admin_classroom_transfer_path(classroom), params: fields.except("expected_suspension_event_id")
    end.not_to change(ClassroomTransferRequest, :count)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.stale"))

    post admin_classroom_transfer_path(classroom), params: expected_fields
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.transfer_requests.sole).to be_pending
  end

  it "records the administrator's automatic restoration option without changing the classroom before acceptance" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    sign_in admin

    post admin_classroom_transfer_path(classroom), params: expected_fields.merge(restore_on_acceptance: "1")
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.transfer_requests.sole).to have_attributes(status: "pending", restore_on_acceptance: true)
    expect(classroom.reload).to be_operation_suspended
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.operation_restored).to be_empty
    follow_redirect!
    operations = page.at_css("#classroom_operation_moderation")
    expect(operations.at_css("[data-transfer-target]").text).to eq(replacement.name)
    expect(operations.at_css("[data-transfer-status='pending']").text.strip).to eq(I18n.t("classrooms.transfer_requests.statuses.pending"))
    expect(operations.text).to include(
      I18n.t("classrooms.admin.transfer_target"),
      I18n.t("classrooms.transfer.restore_on_acceptance"),
      I18n.t("classrooms.transfer_requests.suspension_lifted"),
      I18n.t("classrooms.admin.restore_cancels_transfer")
    )
  end

  it "hides the option for regular teacher transfers and rejects a forged automatic restoration option" do
    sign_in teacher
    get new_classroom_transfer_path(classroom, target_teacher_id: replacement.id)
    expect(confirmation_fields(classroom_transfer_path(classroom))).to eq(expected_fields)
    expect(page.at_css("input[name='restore_on_acceptance']")).to be_nil

    expect do
      post classroom_transfer_path(classroom), params: expected_fields.merge(restore_on_acceptance: "1")
    end.not_to change(ClassroomTransferRequest, :count)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.target_unavailable"))
  end

  it "blocks direct requests by non-owners, through the wrong management route, or in an unauthorized classroom state" do
    fields = expected_fields
    sign_in replacement
    get new_classroom_transfer_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    post classroom_transfer_path(classroom), params: fields
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    get new_admin_classroom_transfer_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    post admin_classroom_transfer_path(classroom), params: fields
    expect(response).to have_http_status(:not_found)

    sign_in admin
    get new_admin_classroom_transfer_path(classroom)
    expect(response).to redirect_to(root_path)
    post admin_classroom_transfer_path(classroom), params: fields
    expect(response).to redirect_to(root_path)
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get new_classroom_transfer_path(classroom), params: { transfer_context: "admin" }
    expect(response).to have_http_status(:not_found)
    sign_in teacher
    post classroom_transfer_path(classroom), params: fields
    expect(response).to redirect_to(root_path)
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end

  it "rejects a confirmation from a previous assignment after the original teacher returns" do
    sign_in teacher
    get new_classroom_transfer_path(classroom), params: { target_teacher_id: replacement.id }
    fields = confirmation_fields(classroom_transfer_path(classroom))
    post classroom_transfer_path(classroom), params: fields
    Classrooms::Transfer.new(classroom.transfer_requests.pending.sole, actor: replacement).call!
    classroom.reload
    sign_in replacement
    post classroom_transfer_path(classroom), params: expected_fields(teacher)
    Classrooms::Transfer.new(classroom.transfer_requests.pending.sole, actor: teacher).call!
    sign_in teacher

    expect { post classroom_transfer_path(classroom), params: fields }.not_to change { classroom.lifecycle_events.teacher_transferred.count }
    expect(response).to redirect_to(new_classroom_transfer_path(classroom))
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.stale"))
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 3)
  end

  it "shows a failed transfer when the selected teacher loses eligibility before submission" do
    sign_in teacher
    get new_classroom_transfer_path(classroom), params: { target_teacher_id: replacement.id }
    fields = confirmation_fields(classroom_transfer_path(classroom))
    replacement.update!(teacher: false)

    post classroom_transfer_path(classroom), params: fields
    expect(response).to redirect_to(new_classroom_transfer_path(classroom))
    follow_redirect!
    expect(page.text).to include(I18n.t("classrooms.transfer.target_unavailable"))
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
  end
end
