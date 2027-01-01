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
    %w[target_teacher_id expected_teacher_id expected_teacher_assignment_version].to_h do |field|
      [ field, form.at_css("input[name='#{field}']")["value"] ]
    end
  end

  def expected_fields(target = replacement, room: classroom)
    { "target_teacher_id" => target.id.to_s, "expected_teacher_id" => room.teacher_id.to_s,
      "expected_teacher_assignment_version" => room.teacher_assignment_version.to_s }
  end

  it "shows the transfer entry only to the authorized actor for the classroom state" do
    pending = create_classroom(teacher, lifecycle_status: :pending_approval)
    sign_in teacher
    get edit_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_classroom_transfer_path(classroom)}']").text).to eq(I18n.t("classrooms.actions.transfer"))
    get edit_classroom_path(pending)
    expect(page.at_css("a[href='#{new_classroom_transfer_path(pending)}']")).to be_nil

    sign_in admin
    get admin_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")).to be_nil
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get admin_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_admin_classroom_transfer_path(classroom)}']")).to be_present

    sign_in teacher
    get edit_classroom_path(classroom)
    expect(page.at_css("a[href='#{new_classroom_transfer_path(classroom)}']")).to be_nil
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
    cards = page.css("[data-transfer-candidate]")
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

  it "creates only a pending request from the teacher confirmation and shows the audit after acceptance" do
    sign_in teacher
    get new_classroom_transfer_path(classroom), params: { target_teacher_id: replacement.id }
    expect(page.text).to include(I18n.t("classrooms.transfer.teacher_confirmation"),
      I18n.t("classrooms.transfer.private_conversations"), I18n.t("classrooms.transfer.preserved_data"), I18n.t("classrooms.transfer.preserved_status"))
    fields = confirmation_fields(classroom_transfer_path(classroom))

    expect {
      post classroom_transfer_path(classroom), params: fields.merge(status: :accepted, processed_by_id: replacement.id)
    }.not_to change(Notification, :count)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(edit_classroom_path(classroom))
    expect(flash[:notice]).to eq(I18n.t("classrooms.transfer.requested"))
    expect(classroom.reload).to have_attributes(teacher:, teacher_assignment_version: 1)
    transfer_request = classroom.transfer_requests.sole
    expect(transfer_request).to have_attributes(status: "pending", requester: teacher, target_teacher: replacement, processed_by: nil)
    expect(classroom.lifecycle_events.teacher_transferred).to be_empty
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect { post classroom_transfer_path(classroom), params: fields }.not_to change(ClassroomTransferRequest, :count)
    expect(flash[:alert]).to eq(I18n.t("classrooms.transfer.pending_request"))

    Classrooms::Transfer.new(transfer_request, actor: replacement).call!
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    get edit_classroom_path(classroom)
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

    post admin_classroom_transfer_path(classroom), params: fields
    expect(response).to redirect_to(admin_classroom_path(classroom))
    expect(classroom.reload).to be_operation_suspended
    expect(classroom).to have_attributes(teacher:, teacher_assignment_version: 1)
    transfer_request = classroom.transfer_requests.sole
    expect(transfer_request).to have_attributes(status: "pending", requester: admin, authority: "platform")
    Classrooms::Transfer.new(transfer_request, actor: replacement).call!
    expect(classroom.reload).to have_attributes(teacher: replacement, teacher_assignment_version: 2)
    follow_redirect!
    event = page.at_css("[data-classroom-event='teacher_transferred']")
    expect(event.at_css("[data-history-actor]").text).to include(admin.name)
    expect(event.at_css("[data-role-badge='global_admin']")).to be_present
    expect(event.text).to include(teacher.name, replacement.name)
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
