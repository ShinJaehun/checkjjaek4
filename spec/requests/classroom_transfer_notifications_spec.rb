require "rails_helper"

RSpec.describe "Classroom transfer notifications", type: :request do
  let(:teacher) { create_user("Current Reader", teacher: true, default_avatar_index: 1) }
  let(:target) { create_user("Next Reader", teacher: true, default_avatar_index: 2) }
  let(:admin) { create_user("Platform Operator", global_admin: true) }
  let(:other) { create_user("Other Reader", teacher: true) }
  let(:classroom) do
    Classroom.create!(teacher:, name: "Reading <i data-injected> Room", lifecycle_status: :active, approved_at: Time.current)
  end

  def create_user(name, **attributes)
    email = "classroom-notice-#{name.parameterize}@example.com"
    User.create!(name:, email:, password: "password123!", **attributes)
  end

  def request_transfer(actor: classroom.teacher, recipient: target, restore_on_acceptance: false)
    classroom.reload
    Classrooms::RequestTransfer.new(classroom, actor:, target_teacher: recipient,
      expected_teacher_id: classroom.teacher_id, expected_teacher_assignment_version: classroom.teacher_assignment_version,
      expected_suspension_event_id: classroom.current_suspension_event&.id, restore_on_acceptance:).call!
  end

  def notices(action)
    Notification.where(action:)
  end

  def card_with(message)
    Nokogiri::HTML(response.body).css("article").find do |card|
      notification_text(card.at_css("a > p")) == message
    end
  end

  def expect_classroom_thumbnail(card, name: classroom.name, person: nil, system_branded: false)
    message = card.at_css("a > p")
    identities = message.css("[data-notification-identity]").group_by { |identity| notification_text(identity) }
    expect(identities.keys).to contain_exactly(*[ name, person&.name ].compact)
    classroom_identity = identities.fetch(name).sole
    expect(classroom_identity.at_css(".inline-block.align-middle > .size-6 [data-icon='users-round']")).to be_present
    expect(classroom_identity.children.last).to be_text
    expect(classroom_identity.children.last.text).to eq(name)
    if person
      person_identity = identities.fetch(person.name).sole
      thumbnail = person_identity.at_css(".inline-block.align-middle > img.size-6")
      if person.avatar.attached?
        expect(thumbnail["src"]).to eq(user_avatar_image_path(person, size: 128))
      else
        expect(thumbnail["src"]).to include(format("user_profile_%02d_128", person.default_avatar_index))
      end
      expect(person_identity.children.last.text).to eq(person.name)
    else
      expect(message.css("img")).to be_empty
    end

    official_image = card.at_css("a > [data-notification-official-image]")
    if system_branded
      expect(official_image.at_css("img.size-6[src*='system_admin_128']")).to be_present
    else
      expect(official_image).to be_nil
    end
  end

  it "shows a teacher's incoming request in both languages and links the completed result to a safe list" do
    request = request_transfer
    expect(notices(:classroom_transfer_requested).sole).to have_attributes(recipient: target, actor: teacher)

    sign_in target
    I18n.with_locale(:ko) { get notifications_path }
    card = card_with("#{classroom.name}의 담당 교사 #{teacher.name} 선생님이 교실 인수를 요청했습니다.")
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect_classroom_thumbnail(card, person: teacher)
    expect(card.text).to include(teacher.name)
    expect(card.text).not_to include(teacher.email)
    expect(card.at_css("[data-injected]")).to be_nil
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("#{teacher.name}, the teacher of #{classroom.name}, asked you to take over the classroom."),
      person: teacher)

    patch accept_classroom_transfer_request_path(request)
    completed = notices(:classroom_transfer_completed).sole
    expect(completed).to have_attributes(recipient: teacher, actor: target)
    expect(completed.notifiable.actor).to eq(teacher)
    sign_in teacher
    get notifications_path
    card = card_with("#{target.name} 선생님이 #{classroom.name}을 인수했습니다.")
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect_classroom_thumbnail(card, person: target)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("#{target.name} took over #{classroom.name}."), person: target)
    get edit_classroom_path(classroom)
    expect(response).to have_http_status(:not_found)
  end

  it "notifies only the administrator and previous teacher of a platform transfer and restores operations once" do
    File.open(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")) do |file|
      teacher.avatar.attach(io: file, filename: "previous-teacher-avatar.png", content_type: "image/png")
    end
    expect(teacher.reload.avatar).to be_attached
    classroom.suspend_operation!(actor: admin, reason: "Review")
    request = request_transfer(actor: admin, restore_on_acceptance: true)
    sign_in target
    get notifications_path
    card = card_with("시스템 관리자가 #{teacher.name} 선생님이 담당하는 #{classroom.name}의 인수를 요청했습니다.")
    expect_classroom_thumbnail(card, person: teacher, system_branded: true)
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect(card.text).not_to include(admin.name, admin.email)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("A system administrator asked you to take over #{classroom.name} from #{teacher.name}."),
      person: teacher, system_branded: true)

    patch accept_classroom_transfer_request_path(request)
    expect(response).to redirect_to(classroom_path(classroom))
    patch accept_classroom_transfer_request_path(request)
    expect(notices(:classroom_transfer_completed).pluck(:recipient_id)).to contain_exactly(admin.id, teacher.id)
    event = classroom.lifecycle_events.teacher_transferred.sole
    expect(event).to have_attributes(actor: admin, previous_teacher: teacher, teacher: target)
    expect(notices(:classroom_transfer_completed).pluck(:actor_id).uniq).to eq([ target.id ])
    expect(notices(:classroom_operation_restored).sole).to have_attributes(recipient: target, actor: admin)
    expect(notices(:classroom_operation_restoration_requested)).to be_empty

    sign_in admin
    get notifications_path
    card = card_with("#{target.name} 선생님이 #{classroom.name}을 인수했습니다.")
    expect(card.at_css("a")["href"]).to eq(admin_classroom_path(classroom))
    expect_classroom_thumbnail(card, person: target, system_branded: true)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("#{target.name} took over #{classroom.name}."), person: target, system_branded: true)

    sign_in teacher
    get notifications_path
    card = card_with("#{classroom.name}의 담당 교사가 #{target.name} 선생님으로 변경되었습니다.")
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect(card.text).to include(target.name)
    expect_classroom_thumbnail(card, person: target, system_branded: true)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("#{target.name} became the new teacher of #{classroom.name}."), person: target, system_branded: true)
    get classroom_path(classroom)
    expect(response).to have_http_status(:not_found)

    classroom.reload.suspend_operation!(actor: admin, reason: "Later review")
    event = classroom.current_suspension_event
    expect(Notification.where(notifiable: event).sole.recipient).to eq(target)
  ensure
    teacher.avatar.blob.delete if teacher.avatar.attached?
  end

  it "notifies the requester of rejection and the target of direct cancellation" do
    request = request_transfer
    sign_in target
    patch reject_classroom_transfer_request_path(request)
    expect(notices(:classroom_transfer_rejected).sole).to have_attributes(recipient: teacher, actor: target)
    expect(notices(:classroom_transfer_completed)).to be_empty

    request = request_transfer
    sign_in teacher
    get notifications_path
    card = card_with("#{target.name} 선생님이 #{classroom.name}의 인계 요청을 거절했습니다.")
    expect(card.at_css("a")["href"]).to eq(edit_classroom_path(classroom))
    expect_classroom_thumbnail(card, person: target)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("#{target.name} declined the transfer request for #{classroom.name}."), person: target)
    patch cancel_classroom_transfer_request_path(request)
    expect(notices(:classroom_transfer_cancelled).sole).to have_attributes(recipient: target, actor: teacher)
    expect(notices(:classroom_transfer_auto_cancelled)).to be_empty

    sign_in target
    get notifications_path
    expect_classroom_thumbnail(card_with("#{teacher.name} 선생님이 #{classroom.name}의 인계 요청을 취소했습니다."), person: teacher)
    I18n.with_locale(:en) { get notifications_path }
    card = card_with("#{teacher.name} cancelled the transfer request for #{classroom.name}.")
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect_classroom_thumbnail(card, person: teacher)
  end

  it "uses the official administrator identity for direct platform cancellation" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    request = request_transfer(actor: admin)
    Classrooms::Transfer.new(request, actor: admin).cancel!

    sign_in target
    get notifications_path
    card = card_with("시스템 관리자가 #{classroom.name}의 인계 요청을 취소했습니다.")
    expect_classroom_thumbnail(card, system_branded: true)
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect(card.text).not_to include(admin.name, admin.email, teacher.name)
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("A system administrator cancelled the transfer request for #{classroom.name}."), system_branded: true)
  end

  it "keeps the system logo for a platform request declined by a teacher" do
    classroom.suspend_operation!(actor: admin, reason: "Review")
    request = request_transfer(actor: admin)
    Classrooms::Transfer.new(request, actor: target).reject!

    sign_in admin
    get notifications_path
    card = card_with("#{target.name} 선생님이 #{classroom.name}의 인계 요청을 거절했습니다.")
    expect_classroom_thumbnail(card, person: target, system_branded: true)
    expect(card.at_css("a")["href"]).to eq(admin_classroom_path(classroom))
  end

  it "delivers an automatic cancellation to both participants even when the target is suspended" do
    request = request_transfer
    Users::SuspendAccount.new(target, actor: admin, public_reason: "other", internal_note: "Internal review memo").call!
    expect(request.reload).to have_attributes(status: "cancelled", processed_by: admin, cancellation_reason: "target_account_suspended")
    event = classroom.lifecycle_events.teacher_transfer_auto_cancelled.sole
    expect(event).to have_attributes(actor: admin, transfer_request: request)
    2.times { Notifications::ClassroomLifecycleNotifier.schedule(event:) }
    expect(notices(:classroom_transfer_auto_cancelled).pluck(:recipient_id, :actor_id)).to contain_exactly(
      [ teacher.id, nil ], [ target.id, nil ]
    )

    sign_in teacher
    get notifications_path
    card = card_with("#{classroom.name}의 인계 요청이 자동으로 취소되었습니다.")
    expect_classroom_thumbnail(card, system_branded: true)
    expect(card.at_css("[data-notification-public-reason]")).to be_nil
    expect(card.text).not_to include("target_account_suspended", "Internal review memo", admin.name)
    expect(card.at_css("a")["href"]).to eq(edit_classroom_path(classroom))
    I18n.with_locale(:en) { get notifications_path }
    expect_classroom_thumbnail(card_with("The transfer request for #{classroom.name} was automatically cancelled."), system_branded: true)
  end

  it "audits and delivers one restoration request per suspension without counting it as a transition" do
    first_suspension = classroom.suspend_operation!(actor: admin, reason: "First review")
    request = request_transfer(actor: admin)
    Classrooms::Transfer.new(request, actor: target).call!
    last_change = classroom.latest_lifecycle_change_id
    sign_in target
    Classroom.transaction(requires_new: true) do
      post classroom_operation_restoration_request_path(classroom), params: { expected_teacher_assignment_version: 2 }
      raise ActiveRecord::Rollback
    end
    expect(classroom.reload.operation_restoration_requested_at).to be_nil
    expect(classroom.lifecycle_events.operation_restoration_requested).to be_empty
    expect(notices(:classroom_operation_restoration_requested)).to be_empty

    2.times do
      post classroom_operation_restoration_request_path(classroom), params: { expected_teacher_assignment_version: 2 }
      expect(response).to redirect_to(edit_classroom_path(classroom))
    end

    event = classroom.lifecycle_events.operation_restoration_requested.sole
    expect(event).to have_attributes(suspension_event: first_suspension, actor: target)
    expect(classroom.latest_lifecycle_change_id).to eq(last_change)
    expect(notices(:classroom_operation_restoration_requested).sole).to have_attributes(notifiable: event, recipient: admin, actor: target)

    sign_in admin
    I18n.with_locale(:en) { get notifications_path }
    card = card_with("#{target.name} asked to restore operations at #{classroom.name}.")
    expect(card.at_css("a")["href"]).to eq(admin_classroom_path(classroom))
    expect_classroom_thumbnail(card, person: target)

    admin.update_column(:global_admin, false)
    get notifications_path
    card = card_with("#{target.name} 선생님이 #{classroom.name}의 운영 복구를 요청했습니다.")
    expect(card.at_css("a")["href"]).to eq(notifications_path)
    expect_classroom_thumbnail(card, person: target)
    admin.update_column(:global_admin, true)

    Users::ChangeTeacherQualification.new(target, actor: admin, action: :revoke,
      reason: "Qualification ended", expected_change_id: nil).call!
    request = request_transfer(actor: admin, recipient: other)
    Classrooms::Transfer.new(request, actor: other).call!
    expect(classroom.reload.operation_restoration_requested_at).to be_nil
    sign_in other
    post classroom_operation_restoration_request_path(classroom), params: { expected_teacher_assignment_version: 3 }
    expect(classroom.reload.operation_restoration_requested_at).to be_present
    expect(classroom.lifecycle_events.operation_restoration_requested.sole).to eq(event)
    expect(notices(:classroom_operation_restoration_requested).count).to eq(1)

    classroom.reload.restore_operation!(actor: admin, reason: "Approved")
    second_suspension = classroom.suspend_operation!(actor: admin, reason: "Second review")
    request = request_transfer(actor: admin, recipient: teacher)
    Classrooms::Transfer.new(request, actor: teacher).call!
    sign_in teacher
    post classroom_operation_restoration_request_path(classroom), params: { expected_teacher_assignment_version: 4 }
    expect(classroom.lifecycle_events.operation_restoration_requested.pluck(:suspension_event_id)).to contain_exactly(
      first_suspension.id, second_suspension.id
    )
    expect(notices(:classroom_operation_restoration_requested).pluck(:recipient_id)).to eq([ admin.id, admin.id ])
  end

  it "preserves the recorded name after rename and sender withdrawal, and cleans up a withdrawing recipient" do
    original_name = classroom.name
    request = request_transfer
    notice = notices(:classroom_transfer_requested).sole
    Classrooms::Transfer.new(request, actor: teacher).cancel!
    classroom.reload.update!(name: "Renamed Classroom")
    classroom.close_operation!(actor: teacher, reason: "Term ended")
    Users::WithdrawAccount.new(teacher, current_password: "password123!").call!

    sign_in target
    get notifications_path
    card = card_with("#{original_name}의 교실 인수를 요청받았습니다.")
    expect(card.at_css("a")["href"]).to eq(classrooms_path)
    expect(card.text).not_to include("Renamed Classroom", "Current Reader")
    expect_classroom_thumbnail(card, name: original_name)
    expect(notice.reload.actor).to be_withdrawn
    I18n.with_locale(:en) { get notifications_path }
    expect(card_with("You received a request to take over #{original_name}.")).to be_present

    Users::WithdrawAccount.new(target, current_password: "password123!").call!
    expect(notices(:classroom_transfer_requested)).to be_empty
    expect(notices(:classroom_transfer_cancelled)).to be_empty
  end

  it "shows transfer outcomes and restoration requests in both authorized histories" do
    declined = request_transfer
    Classrooms::Transfer.new(declined, actor: target).reject!
    cancelled = request_transfer
    Classrooms::Transfer.new(cancelled, actor: teacher).cancel!
    request_transfer(recipient: other)
    classroom.suspend_operation!(actor: admin, reason: "Public review")
    platform_request = request_transfer(actor: admin)
    Classrooms::Transfer.new(platform_request, actor: admin).cancel!
    Classrooms::Transfer.new(request_transfer(actor: admin), actor: target).call!

    sign_in target
    post classroom_operation_restoration_request_path(classroom), params: { expected_teacher_assignment_version: 2 }
    get edit_classroom_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("#classroom_history")).to be_nil

    classroom.reload.restore_operation!(actor: admin, reason: "Review complete")
    request_transfer(recipient: other)
    Users::SuspendAccount.new(other, actor: admin, public_reason: "other", internal_note: "Private account memo").call!

    { admin => admin_classroom_path(classroom), target => edit_classroom_path(classroom) }.each do |viewer, path|
      sign_in viewer
      get path
      history = Nokogiri::HTML(response.body).at_css("#classroom_history")
      {
        teacher_transfer_requested: "교실 인계 요청",
        teacher_transfer_rejected: "교실 인계 거절",
        teacher_transfer_cancelled: "교실 인계 수동 취소",
        teacher_transfer_auto_cancelled: "교실 인계 자동 취소",
        operation_restoration_requested: "교실 운영 복구 요청"
      }.each do |type, title|
        cards = history.css("[data-classroom-event='#{type}']")
        expect(cards).not_to be_empty
        cards.each do |card|
          expect(card.at_css("h3").text).to eq(title)
          expect(card["class"].split).to include("border-stone-200", "bg-white")
          expect(card.at_css("time")["datetime"]).to be_present
        end
      end

      rejection = history.at_css("[data-classroom-event='teacher_transfer_rejected']")
      expect(rejection.at_css("[data-role-badge='teacher']")).to be_present
      actor_path = viewer == admin ? admin_user_path(target) : user_path(target)
      expect(rejection.at_css("[data-history-actor] a")["href"]).to eq(actor_path)
      expect(rejection.at_css("[data-history-detail='requester']").text).to include(teacher.name)

      platform_cancel, teacher_cancel = history.css("[data-classroom-event='teacher_transfer_cancelled']").to_a
      expect(platform_cancel.at_css("[data-role-badge='global_admin']")).to be_present
      expect(teacher_cancel.at_css("[data-role-badge='lead_teacher']")).to be_present
      expect(teacher_cancel.at_css("[data-history-actor]").text).to eq(teacher.name)
      expect(teacher_cancel.at_css("[data-history-detail='target_teacher']").text).to include(target.name)
      if viewer == admin
        expect(platform_cancel.at_css("[data-history-actor] a")["href"]).to eq(admin_user_path(admin))
      else
        expect(platform_cancel.at_css("[data-history-actor]").text).to eq("시스템 관리자")
        expect(platform_cancel.at_css("[data-history-actor] a")).to be_nil
      end

      private_cancel, public_cancel = history.css("[data-classroom-event='teacher_transfer_auto_cancelled']").to_a
      expect(public_cancel.at_css("[data-history-actor]").text).to eq("시스템")
      expect(public_cancel.at_css("[data-role-badge]")).to be_nil
      expect(public_cancel.at_css("[data-history-detail='requester']").text).to include(teacher.name)
      expect(public_cancel.at_css("[data-history-detail='target_teacher']").text).to include(other.name)
      expect(public_cancel.at_css("[data-history-detail='cause']").text).to include("교실 운영 정지")
      if viewer == admin
        expect(private_cancel.at_css("[data-history-detail='cause']").text).to include("인계 대상의 계정 정지")
      else
        expect(private_cancel.at_css("[data-history-detail='cause']")).to be_nil
      end
      expect(private_cancel.text).not_to include("target_account_suspended", "Private account memo", other.email)

      restoration_request = history.at_css("[data-classroom-event='operation_restoration_requested']")
      expect(restoration_request.at_css("[data-history-actor] a")["href"]).to eq(actor_path)
      expect(restoration_request.at_css("[data-role-badge='lead_teacher']")).to be_present
      %w[teacher_transferred operation_suspended operation_restored].each do |type|
        expect(history.at_css("[data-classroom-event='#{type}']")["class"].split).to include("border-amber-200", "bg-amber-50")
      end
      expect(history.at_css("[data-classroom-event='operation_restored']").text).to include("Review complete")
    end
  end

  it "does not send an automatic cancellation to the withdrawing target" do
    request = request_transfer
    Users::WithdrawAccount.new(target, current_password: "password123!").call!

    expect(request.reload).to have_attributes(cancellation_reason: "target_account_withdrawn", processed_by: target)
    expect(notices(:classroom_transfer_auto_cancelled).sole).to have_attributes(recipient: teacher, actor: nil)
    expect(target.received_notifications).to be_empty
  end

  it "discards transfer and auto-cancellation notifications when the enclosing transaction rolls back" do
    classroom
    teacher
    target
    Classroom.transaction(requires_new: true) do
      request_transfer
      raise ActiveRecord::Rollback
    end
    expect(classroom.transfer_requests.reload).to be_empty
    expect(classroom.lifecycle_events.teacher_transfer_requested).to be_empty
    expect(notices(:classroom_transfer_requested)).to be_empty

    request = request_transfer
    Classroom.transaction(requires_new: true) do
      classroom.close_operation!(actor: teacher, reason: "Rolled-back closure")
      raise ActiveRecord::Rollback
    end
    expect(request.reload).to be_pending
    expect(classroom.lifecycle_events.teacher_transfer_auto_cancelled).to be_empty
    expect(notices(:classroom_transfer_auto_cancelled)).to be_empty
  end

  it "keeps a completed transfer and its audit event when post-commit delivery fails" do
    request = request_transfer
    allow(Notifications::EventDelivery).to receive(:deliver_to).and_raise(ActiveRecord::RecordNotSaved)
    sign_in target
    patch accept_classroom_transfer_request_path(request)

    expect(response).to redirect_to(classroom_path(classroom))
    expect(request.reload).to be_accepted
    expect(classroom.reload.teacher).to eq(target)
    expect(classroom.lifecycle_events.teacher_transferred.sole.transfer_request).to eq(request)
    expect(notices(:classroom_transfer_completed)).to be_empty
  end
end
