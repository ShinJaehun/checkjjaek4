require "rails_helper"

RSpec.describe "Internal group admin transfer history", type: :request do
  let(:owner) { User.create!(name: "Original admin", email: "group-transfer-history-owner@example.com", password: "password123!") }
  let(:target) { User.create!(name: "Transfer recipient", email: "group-transfer-history-target@example.com", password: "password123!") }
  let(:platform_admin) do
    User.create!(name: "Moderation actor", email: "group-transfer-history-platform@example.com", password: "password123!", global_admin: true)
  end
  let(:group) { Group.create!(name: "Reading group", group_admin: owner, lifecycle_status: :active) }

  before { group.group_memberships.create!(user: target, status: :active) }

  def request_transfer(target)
    Groups::RequestAdminTransfer.new(group, actor: group.group_admin, target:,
      expected_admin_id: group.group_admin_id, expected_admin_transfer_version: group.admin_transfer_version).call!
  end

  it "shows the five events with their participants, actual actor, role at the time, and safe reason in settings" do
    suspended_member = User.create!(name: "Suspended member", email: "group-transfer-history-suspended@example.com", password: "password123!")
    group.group_memberships.create!(user: suspended_member, status: :active)
    rejected = request_transfer(target).reject!(by: target)
    cancelled = request_transfer(target).cancel!(by: owner)
    automatic = request_transfer(suspended_member)
    Users::SuspendAccount.new(suspended_member, actor: platform_admin, public_reason: "harassment_or_threats",
      internal_note: "Private account moderation note").call!
    completed = request_transfer(target)
    group.accept_admin_transfer!(completed, by: target)

    sign_in target
    get edit_group_path(group)
    expect(response).to have_http_status(:ok)

    cards = Nokogiri::HTML(response.body).css('#group_operation_history [data-history-kind="admin_transfer"]')
    expect(cards.map { |card| card["data-history-entry"] }).to eq(
      %w[accepted requested automatically_cancelled requested cancelled requested rejected requested]
    )
    expect(cards.map { |card| card.at_css("h3").text }.uniq).to eq([
      "동아리 관리자 인계 완료", "동아리 관리자 인계 요청", "동아리 관리자 인계 자동 취소",
      "동아리 관리자 인계 수동 취소", "동아리 관리자 인계 거절"
    ])

    [
      [ completed, "accepted", target, "regular" ],
      [ completed, "requested", owner, "group_admin" ],
      [ rejected, "rejected", target, "regular" ],
      [ cancelled, "cancelled", owner, "group_admin" ],
      [ automatic, "automatically_cancelled", platform_admin, "global_admin" ]
    ].each do |request, event_type, actor, role|
      card = cards.find do |entry|
        entry["data-history-entry"] == event_type && entry["data-admin-transfer-request-id"] == request.id.to_s
      end
      expect(card.at_css("[data-history-actor]").text).to eq(actor.name)
      expect(card.at_css(%([data-role-badge="#{role}"]))).to be_present
      expect(card.at_css("time")["datetime"]).to eq(request.events.find_by!(event_type:).created_at.iso8601)
      expect(card["class"].split).to include(event_type == "accepted" ? "bg-amber-50" : "bg-white")
      if event_type == "accepted"
        expect(card.at_css('[data-history-detail="previous_admin"]').text).to include("이전 관리자", owner.name)
        expect(card.at_css('[data-history-detail="new_admin"]').text).to include("신규 관리자", target.name)
      else
        expect(card.at_css('[data-history-detail="requester"]').text).to include("요청자", owner.name)
        expect(card.at_css('[data-history-detail="target"]').text).to include("인계 대상", request.target.name)
      end
    end

    automatic_card = cards.find { |card| card["data-history-entry"] == "automatically_cancelled" }
    expect(automatic_card.at_css('[data-history-detail="reason"]').text).to include("계정 상태 변경")
    expect(automatic_card.at_css("[data-history-actor] a")).to be_nil
    expect(cards.first.at_css("[data-history-actor] a")["href"]).to eq(user_path(target))
    expect(cards.first.at_css('[data-role-badge="regular"]').text).to eq("회원")
    expect(response.body).not_to include("target_account_suspended", "harassment_or_threats", "괴롭힘·위협 행위", "Private account moderation note")

    I18n.with_locale(:en) { get edit_group_path(group) }
    english_cards = Nokogiri::HTML(response.body).css('#group_operation_history [data-history-kind="admin_transfer"]')
    expect(english_cards.map { |card| card.at_css("h3").text }.uniq).to eq([
      "Club admin transfer completed", "Club admin transfer requested", "Club admin transfer automatically cancelled",
      "Club admin transfer cancelled by requester", "Club admin transfer declined"
    ])
    expect(english_cards.find { |card| card["data-history-entry"] == "automatically_cancelled" }.text).to include("Account status changed")
  end

  it "shows one completion card and preserves role change audits, including system admin changes" do
    group.transfer_admin_to!(target, by: platform_admin)
    group.reload
    completed = request_transfer(owner)
    group.accept_admin_transfer!(completed, by: owner)

    sign_in owner
    get edit_group_path(group)
    history = Nokogiri::HTML(response.body).at_css("#group_operation_history")
    expect(history.css('[data-history-entry="accepted"]').length).to eq(1)

    get group_members_path(group)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('[data-history-kind="admin_transfer"]')).to be_nil
    audit = page.at_css("#membership-operations-history")
    expect(audit.text).to include("Original admin님의 관리자 권한을 해제했습니다", "Transfer recipient님에게 관리자 권한을 부여했습니다")
    expect(audit.text).not_to include("Transfer recipient님의 관리자 권한을 해제했습니다", "Original admin님에게 관리자 권한을 부여했습니다")
    expect(group.group_membership_events.where(admin_transfer_request_id: completed.id).pluck(:event_type))
      .to contain_exactly("admin_role_revoked", "admin_role_granted")

    sign_in platform_admin
    get group_members_path(group, context: "admin")
    audit = Nokogiri::HTML(response.body).at_css("#membership-operations-history")
    expect(audit.text).to include("Transfer recipient님의 관리자 권한을 해제했습니다", "Original admin님에게 관리자 권한을 부여했습니다")
    get edit_group_path(group)
    expect(response).to redirect_to(root_path)

    sign_in target
    get edit_group_path(group)
    expect(response).to redirect_to(root_path)
  end
end
