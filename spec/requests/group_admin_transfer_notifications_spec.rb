require "rails_helper"

RSpec.describe "Group admin transfer notifications", type: :request do
  let(:password) { "password123!" }
  let(:owner) { create_user("Current Reader", default_avatar_index: 1) }
  let(:target) { create_user("Next Reader", default_avatar_index: 2) }
  let(:platform_admin) { create_user("System Operator", global_admin: true) }
  let(:group) { Group.create!(name: "Reading <i data-injected> Club", group_admin: owner, lifecycle_status: :active, group_type: :private_group) }
  let!(:membership) { group.group_memberships.create!(user: target, status: :active) }

  def create_user(name, **attributes)
    User.create!(name:, email: "group-transfer-notice-#{name.parameterize}@example.com", password:, **attributes)
  end

  def request_transfer
    Groups::RequestAdminTransfer.new(group, actor: owner, target:, expected_admin_id: owner.id,
      expected_admin_transfer_version: group.admin_transfer_version).call!
  end

  def notices(action)
    Notification.where(action:)
  end

  def notification_card(message)
    card = Nokogiri::HTML(response.body).css("article").find { |entry| notification_text(entry.at_css("a > p")) == message }
    expect(card).to be_present
    card
  end

  def expect_group_thumbnail(card, actor: nil, system_branded: false)
    message = card.at_css("a > p")
    identities = message.css("[data-notification-identity]").group_by { |identity| notification_text(identity) }
    expect(identities.keys).to contain_exactly(*[ group.name, actor&.name ].compact)
    group_identity = identities.fetch(group.name).sole
    expect(group_identity.at_css(".inline-block.align-middle > .size-6 [data-icon='users-round']")).to be_present
    expect(group_identity.children.last).to be_text
    if actor
      person = identities.fetch(actor.name).sole
      thumbnail = person.at_css(".inline-block.align-middle > img.size-6")
      expect(thumbnail["src"]).to include(format("user_profile_%02d_128", actor.default_avatar_index))
      expect(person.children.last.text).to eq(actor.name)
    else
      expect(message.css("img")).to be_empty
    end
    expect(card.at_css("[data-injected]")).to be_nil

    official_image = card.at_css("a > [data-notification-official-image]")
    if system_branded
      expect(official_image.at_css("img.size-6[src*='system_admin_128']")).to be_present
    else
      expect(official_image).to be_nil
    end
  end

  it "delivers the request and completion once with club branding and links appropriate to the request state" do
    request = request_transfer
    expect { request_transfer }.to raise_error(Groups::RequestAdminTransfer::PendingRequest)
    expect(notices(:group_admin_transfer_requested).sole).to have_attributes(
      recipient: target, actor: owner, notifiable: request.events.requested.sole
    )

    sign_in target
    get notifications_path
    request_text = "#{group.name}의 관리자 #{owner.name}님이 동아리 인수를 요청했습니다."
    card = notification_card(request_text)
    expect(card.at_css("a")["href"]).to eq(groups_path(anchor: "received-group-admin-transfers"))
    expect_group_thumbnail(card, actor: owner)
    expect(card.text).not_to include(owner.email)
    I18n.with_locale(:en) { get notifications_path }
    expect_group_thumbnail(notification_card("#{owner.name}, the admin of #{group.name}, asked you to take over the club."), actor: owner)

    patch accept_group_admin_transfer_request_path(request)
    expect(response).to redirect_to(group_path(group))
    patch accept_group_admin_transfer_request_path(request)
    expect(notices(:group_admin_transfer_completed).sole).to have_attributes(
      recipient: owner, actor: target, notifiable: request.events.accepted.sole
    )
    expect(Notification.where(action: %i[group_admin_role_granted group_admin_role_revoked])).to be_empty
    get notifications_path
    expect(notification_card(request_text).at_css("a")["href"]).to eq(groups_path)

    sign_in owner
    get notifications_path
    card = notification_card("#{group.name}의 관리자가 #{target.name}님으로 변경되었습니다.")
    expect_group_thumbnail(card, actor: target)
    expect(card.at_css("a")["href"]).to eq(group_path(group))
    I18n.with_locale(:en) { get notifications_path }
    expect_group_thumbnail(notification_card("#{target.name} became the new admin of #{group.name}."), actor: target)

    delete group_group_membership_path(group, group.group_memberships.find_by!(user: owner))
    get notifications_path
    card = notification_card("#{group.name}의 관리자 인계가 완료되었습니다.")
    expect(card.at_css("a")["href"]).to eq(groups_path)
  end

  it "delivers rejection to the requester and manual cancellation to the target" do
    declined = request_transfer
    declined.reject!(by: target)
    cancelled = request_transfer
    cancelled.cancel!(by: owner)
    expect(notices(:group_admin_transfer_rejected).sole).to have_attributes(
      recipient: owner, actor: target, notifiable: declined.events.rejected.sole
    )
    expect(notices(:group_admin_transfer_cancelled).sole).to have_attributes(
      recipient: target, actor: owner, notifiable: cancelled.events.cancelled.sole
    )
    expect(notices(:group_admin_transfer_auto_cancelled)).to be_empty

    sign_in owner
    get notifications_path
    card = notification_card("#{target.name}님이 #{group.name}의 관리자 인계 요청을 거절했습니다.")
    expect_group_thumbnail(card, actor: target)
    expect(card.at_css("a")["href"]).to eq(edit_group_path(group, anchor: "group_operation_history"))
    I18n.with_locale(:en) { get notifications_path }
    expect_group_thumbnail(notification_card("#{target.name} declined the admin transfer request for #{group.name}."), actor: target)

    sign_in target
    get notifications_path
    card = notification_card("#{owner.name}님이 #{group.name}의 관리자 인계 요청을 취소했습니다.")
    expect(card.at_css("a")["href"]).to eq(groups_path)
    expect_group_thumbnail(card, actor: owner)
    I18n.with_locale(:en) { get notifications_path }
    expect_group_thumbnail(notification_card("#{owner.name} cancelled the admin transfer request for #{group.name}."), actor: owner)
  end

  it "uses the system logo and only the public category when automatic cancellation reaches both participants" do
    request = request_transfer
    Users::SuspendAccount.new(target, actor: platform_admin, public_reason: "harassment_or_threats",
      internal_note: "Private account review").call!
    event = request.events.automatically_cancelled.sole
    Notifications::GroupAdminTransferNotifier.schedule(event:)
    expect(notices(:group_admin_transfer_auto_cancelled).where(notifiable: event).pluck(:recipient_id, :actor_id))
      .to contain_exactly([ owner.id, nil ], [ target.id, nil ])

    sign_in owner
    get notifications_path
    card = notification_card("#{group.name}의 관리자 인계 요청이 자동으로 취소되었습니다.")
    expect_group_thumbnail(card, system_branded: true)
    expect(card.at_css("[data-notification-public-reason]").text).to include("계정 상태 변경")
    expect(card.text).not_to include(platform_admin.name, "Private account review", "target_account_suspended", "괴롭힘·위협 행위")
    expect(card.at_css("a")["href"]).to eq(edit_group_path(group, anchor: "group_operation_history"))
    I18n.with_locale(:en) { get notifications_path }
    card = notification_card("The admin transfer request for #{group.name} was automatically cancelled.")
    expect_group_thumbnail(card, system_branded: true)
    expect(card.at_css("[data-notification-public-reason]").text).to include("Account status changed")
  end

  it "suppresses the actual actor and hides a private club's image and detailed links after membership is lost" do
    File.open(Rails.root.join("app/assets/images/logo/main_bk_mobile_480.webp"), "rb") do |image|
      group.profile_image.attach(io: image, filename: "club.webp", content_type: "image/webp",
        metadata: { group_image: true, group_id: group.id, group_image_kind: "profile_image" })
    end
    image_path = group_image_path(group, group.profile_image_attachment, size: :card)
    request = request_transfer
    sign_in target
    get notifications_path
    card = notification_card("#{group.name}의 관리자 #{owner.name}님이 동아리 인수를 요청했습니다.")
    expect(card.at_css("[data-notification-official-image]")).to be_nil
    club_identity, person_identity = card.css("[data-notification-identity]")
    expect(club_identity.text).to eq(group.name)
    expect(club_identity.at_css("img.size-6")["src"]).to eq(image_path)
    expect(person_identity.text).to eq(owner.name)
    expect(person_identity.at_css("img.size-6")["src"]).to include("user_profile_01_128")

    sign_out target
    sign_in owner
    delete remove_group_group_membership_path(group, membership)
    expect(request.reload).to be_automatically_cancelled
    expect(notices(:group_admin_transfer_auto_cancelled).sole).to have_attributes(recipient: target, actor: nil)

    sign_in target
    get notifications_path
    request_card = notification_card("#{group.name}의 관리자 인계 요청을 받았습니다.")
    cancelled_card = notification_card("#{group.name}의 관리자 인계 요청이 자동으로 취소되었습니다.")
    expect(request_card.at_css("[data-notification-official-image] [data-icon='users-round']")).to be_present
    expect(cancelled_card.at_css("[data-notification-official-image] img[src*='system_admin_128']")).to be_present
    [ request_card, cancelled_card ].each do |card_after_removal|
      expect(card_after_removal.at_css("a")["href"]).to eq(groups_path)
      expect(card_after_removal.at_css("[data-notification-identity]")).to be_nil
      expect(card_after_removal.to_html).not_to include(image_path, owner.name)
    end
    expect(cancelled_card.at_css("[data-notification-public-reason]").text).to include("동아리 회원 자격 변경")
  ensure
    group.profile_image.blob.delete if group.profile_image.attached?
  end

  it "preserves sent notices on withdrawal and leaves the withdrawn account's inbox empty" do
    rejected = request_transfer
    rejected.reject!(by: target)
    pending = request_transfer
    Users::WithdrawAccount.new(target, current_password: password).call!
    expect(pending.reload).to have_attributes(cancellation_reason: "target_account_withdrawn", processed_by: target)
    expect(notices(:group_admin_transfer_auto_cancelled).sole).to have_attributes(recipient: owner, actor: nil)
    Notifications::GroupAdminTransferNotifier.schedule(event: rejected.events.requested.sole)
    expect(target.received_notifications).to be_empty
    expect(notices(:group_admin_transfer_rejected).sole).to have_attributes(recipient: owner, actor: target)

    sign_in owner
    get notifications_path
    card = notification_card("#{group.name}의 관리자 인계 요청이 거절되었습니다.")
    expect_group_thumbnail(card)
    expect(card.text).not_to include("Next Reader", User::WITHDRAWN_NAME)
  end

  it "preserves the notice with a safe fallback if its audit event is removed with the club" do
    request_transfer
    notice = notices(:group_admin_transfer_requested).sole
    group.destroy!

    sign_in target
    get notifications_path
    card = notification_card("동아리 관리자 인계 알림입니다.")
    expect(card.at_css("a")["href"]).to eq(groups_path)
    expect(card.text).not_to include(group.name, owner.name)
    expect(notice.reload.notifiable).to be_nil
  end

  it "discards notifications when an enclosing transaction rolls back and keeps accepted transfers when delivery fails" do
    Group.transaction(requires_new: true) do
      request_transfer
      expect(notices(:group_admin_transfer_requested)).to be_empty
      raise ActiveRecord::Rollback
    end
    expect(group.admin_transfer_requests.reload).to be_empty
    expect(notices(:group_admin_transfer_requested)).to be_empty

    request = request_transfer
    Group.transaction(requires_new: true) do
      request.cancel!(by: owner)
      raise ActiveRecord::Rollback
    end
    expect(request.reload).to be_pending
    expect(notices(:group_admin_transfer_cancelled)).to be_empty

    allow(Notifications::EventDelivery).to receive(:deliver_to).and_raise(ActiveRecord::RecordNotSaved)
    sign_in target
    patch accept_group_admin_transfer_request_path(request)
    expect(response).to redirect_to(group_path(group))
    expect(request.reload).to be_accepted
    expect(request.events.accepted.sole.actor).to eq(target)
    expect(notices(:group_admin_transfer_completed)).to be_empty
  end
end
