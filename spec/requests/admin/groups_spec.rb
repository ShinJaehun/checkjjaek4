require "rails_helper"

RSpec.describe "Admin group approvals", type: :request do
  let!(:group_admin) { User.create!(name: "Group admin", email: "admin-group-group_admin@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:group) { Group.create!(group_admin: group_admin, name: "Pending club", group_type: :public_group, application_purpose: "Create a reading circle") }
  let!(:admin) { User.create!(name: "Admin", email: "group-admin@example.com", password: "password123!", password_confirmation: "password123!", global_admin: true) }
  let!(:opening_event) { group.lifecycle_events.create!(actor: group_admin, event_type: :opening_requested, detail: group.application_purpose) }

  def listed_group_ids
    Nokogiri::HTML(response.body).css("tbody tr").filter_map { |row| row["id"]&.delete_prefix("group_")&.to_i }
  end

  it "requires authentication for the inventory" do
    get admin_groups_path
    expect(response).to redirect_to(new_user_session_path)
    get content_admin_group_path(group)
    expect(response).to redirect_to(new_user_session_path)
    get new_admin_group_approval_path(group)
    expect(response).to redirect_to(new_user_session_path)
  end

  it "blocks a non-admin from the approval list and approve action" do
    sign_in group_admin
    missing_group_id = Group.maximum(:id).to_i + 1

    get admin_groups_path
    expect(response).to redirect_to(root_path)

    get admin_group_path(group)
    expect(response).to redirect_to(root_path)

    get content_admin_group_path(group)
    expect(response).to redirect_to(root_path)

    get new_admin_group_approval_path(group)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))

    get new_admin_group_approval_path(missing_group_id)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))

    post admin_group_approvals_path(group)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))

    post admin_group_approvals_path(missing_group_id)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(group.reload).to be_pending_approval
  end

  it "redirects a stale approval page to the filtered admin inventory" do
    stale_group_id = group.id
    group.cancel_pending_application_for_withdrawal!
    sign_in admin

    filters = {
      q: "Pending",
      group_type: "public_group",
      status: "pending_approval",
      operation_status: "normal",
      sort: "oldest",
      page: 2
    }
    get new_admin_group_approval_path(stale_group_id), params: filters

    expect(response).to redirect_to(admin_groups_path(filters))
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
  end

  it "redirects a stale approval submission without creating lifecycle effects" do
    stale_group_id = group.id
    group.cancel_pending_application_for_withdrawal!
    sign_in admin
    allow(Notifications::GroupLifecycleNotifier).to receive(:schedule)
    group_count = Group.count
    lifecycle_event_count = GroupLifecycleEvent.count
    notification_count = Notification.count
    filters = {
      q: "Pending",
      group_type: "public_group",
      status: "pending_approval",
      operation_status: "normal",
      sort: "oldest",
      page: 2
    }

    post admin_group_approvals_path(stale_group_id), params: filters

    expect(response).to redirect_to(admin_groups_path(filters))
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
    expect(Group.count).to eq(group_count)
    expect(GroupLifecycleEvent.count).to eq(lifecycle_event_count)
    expect(Notification.count).to eq(notification_count)
    expect(Notifications::GroupLifecycleNotifier).not_to have_received(:schedule)
  end

  it "lets a global admin list and approve pending groups" do
    allow(ActionController::Parameters).to receive(:action_on_unpermitted_parameters).and_return(:raise)
    long_name = "아주 긴 이름으로 테이블 너비를 확인하는 어린이 독서 토론 동아리"
    group_admin.update!(name: "An administrator with a long display name")
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: long_name, group_type: :private_group)
    sign_in admin

    get admin_groups_path
    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    controls = document.at_css("#admin_group_inventory_controls")
    table = document.at_css("#admin_group_inventory_table")
    expect(document.at_css("main h1").text.strip).to eq("동아리 관리")
    expect(document.at_css("nav[aria-label='운영 관리'] a[aria-current='page']").text.strip).to eq("동아리 관리")
    expect(controls.at_css("form")).to be_present
    expect(controls.at_css("input[type='submit']")["value"]).to eq("검색")
    expect(controls.css("a").map { |link| link.text.strip }).to include("조건 초기화")
    expect(table.css("th").map { |cell| cell.text.strip }).to eq(
      [ "동아리", "동아리 관리자", "활동 회원", "최근 활동", "생성 시각", "작업" ]
    )
    expect(response.body).to include(group.name, group_admin.name, "승인 대기")
    group_row = document.at_css("#group_#{group.id}")
    group_name_cell = group_row.at_css("[data-field='group-name']")
    group_admin_cell = group_row.at_css("[data-field='group-admin']")
    expect(group_name_cell.text).to include(group.name)
    expect(group_name_cell.at_css("[data-group-type='public_group']").text.strip).to eq("공개 동아리")
    expect(group_name_cell.at_css("[data-field='current-status']").text.strip).to eq("승인 대기")
    expect(group_admin_cell.text).to include(group_admin.name.truncate(15), group_admin.email)
    expect(group_admin_cell.at_css("a[href='#{user_path(group_admin)}'][title]")["title"]).to eq(group_admin.name)
    expect(group_admin_cell.at_css(%(img[alt="#{group_admin.name}"]))).to be_present
    group_actions = group_row.at_css("[data-field='actions']")
    expect(group_actions.css("a").map { |link| link.text.strip }).to eq([ "상세", "활동", "회원", "승인" ])
    expect(group_actions.at_css("a[href='#{admin_group_path(group)}']")).to be_present
    expect(group_actions.at_css("a[href='#{content_admin_group_path(group)}']")).to be_present
    expect(group_actions.at_css("a[href='#{group_members_path(group, context: "admin")}']")).to be_present
    expect(group_actions.at_css("a[href='#{new_admin_group_approval_path(group, return_to: "inventory") }']")).to be_present

    active_row = document.at_css("#group_#{active_group.id}")
    active_name_cell = active_row.at_css("[data-field='group-name']")
    name_element = active_name_cell.at_css("[data-group-name]")
    expect(name_element["href"]).to eq(group_path(active_group))
    expect(name_element.text.strip).to eq(long_name.truncate(15))
    expect(name_element["title"]).to eq(long_name)
    expect(active_name_cell.at_css("[data-group-type='private_group']").text.strip).to eq("비공개 동아리")
    expect(active_name_cell.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    active_actions = active_row.at_css("[data-field='actions']")
    expect(active_actions.css("a").map { |link| link.text.strip }).to eq([ "상세", "활동", "회원" ])
    expect(table.css("[data-field='actions'] a").map { |link| link.text.strip }).not_to include("운영 중지", "운영 정지", "운영 복구")
    expect(table.at_css("a[href*='operation_suspensions'], a[href*='operation_restorations']")).to be_nil
    expect(response.body).not_to include("운영 이력", "Create a reading circle")
    expect(response.body).not_to include("신청 정보 갱신")

    rows = table.css("tbody tr")
    cards = document.css("#admin_group_inventory_cards > li")
    expect(cards.map { |card| card["id"].delete_prefix("admin_inventory_card_") }).to eq(rows.map { |row| row["id"] })
    pending_card = document.at_css("#admin_inventory_card_group_#{group.id}")
    expect(pending_card.at_css("[data-field='group-name'] a").text.strip).to eq(group.name)
    expect(pending_card.at_css("header [data-group-type='public_group']").text.strip).to eq(I18n.t("groups.types.public_group"))
    expect(pending_card.at_css("header [data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.pending_approval"))
    expect(pending_card.at_css("[data-field='group-admin']").text).to include(group_admin.name.truncate(15))
    expect(pending_card.at_css("[data-field='group-admin'] a[href='#{user_path(group_admin)}'][title]")["title"]).to eq(group_admin.name)
    expect(pending_card.at_css("[data-field='group-admin'] img")["alt"]).to eq(group_admin.name)
    active_card = document.at_css("#admin_inventory_card_group_#{active_group.id}")
    expect(active_card.at_css("[data-field='active-member-count']").text).to eq(
      I18n.t("groups.active_member_count", count: active_group.group_memberships.active.count)
    )
    created_time = active_card.at_css("header [data-field='created'] time")
    expect(created_time.text).to eq(I18n.l(active_group.created_at, format: :short))
    expect(created_time["datetime"]).to eq(active_group.created_at.iso8601)
    cards.zip(rows).each do |card, row|
      expect(card.css("[data-field='actions'] a").map { |link| link["href"] }).to eq(
        row.css("[data-field='actions'] a").map { |link| link["href"] }
      )
    end

    get admin_group_path(group)
    detail_page = Nokogiri::HTML(response.body)
    opening_card = detail_page.at_css("[data-history-entry='opening_requested']")
    expect(response.body).to include("승인 대기", "운영 이력")
    expect(detail_page.at_css("#admin_group_identity a[href='#{content_admin_group_path(group)}']").text.strip).to eq("활동")
    expect(detail_page.at_css(%(main a[data-back-link="true"][href="#{admin_groups_path}"])).text.strip).to eq("동아리 관리로")
    return_links = detail_page.css(%(main a[data-back-link="true"]))
    expect(return_links.one?).to be(true)
    expect(detail_page.at_css(%(#group_operation_moderation a[href="#{new_admin_group_approval_path(group)}"]))).to be_present
    expect(detail_page.at_css("#group_operation_moderation")).to be_present
    pending_status = detail_page.at_css("#group_operation_moderation [data-field='operation-current-status']")
    expect(pending_status.text.strip).to eq(I18n.t("groups.current_statuses.pending_approval"))
    expect(pending_status["class"]).to include("bg-amber-100")
    expect(detail_page.at_css("#group_operation_moderation a[href*='operation_suspensions'], #group_operation_moderation a[href*='operation_restorations']")).to be_nil
    expect(opening_card.text).to include("개설 목적", "Create a reading circle", "신청", I18n.l(opening_event.created_at, format: :short))
    expect(opening_card.text).not_to include("승인")

    get new_admin_group_approval_path(group), params: { q: "Pending", page: 2 }
    approval_page = Nokogiri::HTML(response.body)
    expect(response).to have_http_status(:ok)
    approval_context = approval_page.at_css("[data-group-action-context]")
    expect(approval_context.text).to include(group.name, "동아리 관리자", group_admin.name)
    expect(approval_context.at_css(%(img[alt="#{group_admin.name}"]))).to be_present
    expect(approval_context.at_css("[data-group-type='public_group']").text.strip).to eq(I18n.t("groups.types.public_group"))
    expect(approval_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.pending_approval"))
    expect(approval_context.at_css("[data-field='current-status']")["class"]).to include("bg-amber-100")
    expect(approval_page.at_css("[data-group-approval-request-context]").text).to include("개설 신청", "Create a reading circle")
    expect(approval_page.at_css(%(form[action="#{admin_group_approvals_path(group, q: "Pending", page: 2)}"]))).to be_present
    expect(approval_page.at_css(%(a[href="#{admin_group_path(group, q: "Pending", page: 2)}"]))).to be_present

    post admin_group_approvals_path(group), params: { q: "Pending", page: 2, authenticity_token: "test-token" }
    expect(response).to redirect_to(admin_group_path(group, q: "Pending", page: 2))
    expect(group.reload).to be_active
    approval = group.lifecycle_events.opening_approved.sole
    expect(approval.actor).to eq(admin)
    expect(approval.created_at).to be_present

    get admin_group_path(group)
    page = Nokogiri::HTML(response.body)
    opening_request_entry = page.at_css("#group_operation_history [data-history-entry='opening_requested']")
    opening_approval_entry = page.at_css("#group_operation_history [data-history-entry='opening_approved']")
    expect(opening_request_entry.text).to include("개설 신청", "개설 목적", "Create a reading circle")
    expect(opening_approval_entry.at_css("h3").text).to eq("개설 승인")
    expect(opening_approval_entry.text).to include(I18n.l(approval.created_at, format: :short))
    expect(opening_approval_entry.text).not_to include("개설 목적")
  end

  it "links each group's latest Jjaek or Comment activity and shows an empty state" do
    book = Book.create!(title: "Group inventory book")
    comment_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Comment activity club", group_type: :public_group)
    book_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Book activity club", group_type: :public_group)
    general = group_admin.jjaeks.create!(group: comment_group, content: "Older group Jjaek", created_at: 2.hours.ago)
    comment = general.comments.create!(user: admin, content: "Latest group comment", created_at: 1.hour.ago)
    group_book = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group: book_group, content: "Latest group book", created_at: 30.minutes.ago)

    sign_in admin
    get admin_groups_path
    document = Nokogiri::HTML(response.body)

    comment_cell = document.at_css("#group_#{comment_group.id} [data-field='latest-activity']")
    expect(comment_cell.text).to include("댓글", I18n.l(comment.created_at, format: :short))
    expect(comment_cell.at_css("a")['href']).to eq(jjaek_path(general, anchor: "comment_#{comment.id}"))
    expect(comment_cell.at_css("[data-activity-kind='comments']")).to be_present
    expect(comment_cell.at_css("[data-activity-kind='comments']")["class"]).to include("bg-amber-100")

    book_cell = document.at_css("#group_#{book_group.id} [data-field='latest-activity']")
    expect(book_cell.text).to include("동아리짹", I18n.l(group_book.created_at, format: :short))
    expect(book_cell.at_css("a")['href']).to eq(jjaek_path(group_book))
    expect(book_cell.at_css("[data-activity-kind='group_general']")).to be_present
    expect(book_cell.at_css("[data-activity-kind='group_general']")["class"]).to include("bg-emerald-100")
    book_card_activity = document.at_css("#admin_inventory_card_group_#{book_group.id} [data-field='latest-activity']")
    [ book_cell, book_card_activity ].each do |activity|
      name = activity.at_css("[data-field='group-name'].truncate")
      expect(name.text.strip).to eq(book_group.name.truncate(15))
      expect(name["title"]).to eq(book_group.name)
    end
    expect(book_card_activity.at_css("a")["href"]).to eq(jjaek_path(group_book))

    expect(document.at_css("#group_#{group.id} [data-field='latest-activity']").text.strip).to eq("-")
    expect(document.at_css("#admin_inventory_card_group_#{group.id} [data-field='latest-activity']").text.strip).to eq("-")
  end

  it "shows a reactivation request with previous closure details" do
    legacy_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Returning club", group_type: :public_group)
    closed_at = Time.current
    legacy_group.update!(lifecycle_status: :inactive, closure_reason: "The first season ended", closed_at: closed_at)
    sign_in admin
    get admin_group_path(legacy_group)
    inactive_status = Nokogiri::HTML(response.body).at_css("#group_operation_moderation [data-field='operation-current-status']")
    expect(inactive_status.text.strip).to eq(I18n.t("groups.current_statuses.inactive"))
    expect(inactive_status["class"]).to include("bg-stone-200")

    legacy_group.update!(lifecycle_status: :pending_approval)
    legacy_group.lifecycle_events.create!(actor: group_admin, event_type: :operations_closed, detail: "The first season ended", created_at: closed_at)
    legacy_group.lifecycle_events.create!(actor: group_admin, event_type: :reactivation_requested)

    get admin_groups_path

    expect(response.body).to include("재운영 승인 대기", "상세", "승인")
    expect(response.body).not_to include("운영 이력", "The first season ended")

    get admin_group_path(legacy_group)
    page = Nokogiri::HTML(response.body)
    identity = page.at_css("#admin_group_identity")
    closure_entry = page.at_css("#group_operation_history [data-history-entry='operations_closed']")
    reactivation_card = page.at_css("#group_operation_history [data-history-entry='reactivation_requested']")
    expect(response.body).to include("재운영 승인 대기", "종료", "재운영 신청", "운영 이력")
    expect(identity.text).not_to include("The first season ended")
    reactivation_status = page.at_css("#group_operation_moderation [data-field='operation-current-status']")
    expect(reactivation_status.text.strip).to eq(I18n.t("groups.current_statuses.reactivation_pending"))
    expect(reactivation_status["class"]).to include("bg-amber-100")
    expect(closure_entry.text).to include("The first season ended", I18n.l(closed_at, format: :short))
    expect(reactivation_card.text).to include("신청")
    expect(reactivation_card.text).not_to include("승인")

    get new_admin_group_approval_path(legacy_group)
    approval_page = Nokogiri::HTML(response.body)
    approval_context = approval_page.at_css("[data-group-action-context]")
    expect(approval_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.reactivation_pending"))
    expect(approval_context.at_css("[data-field='current-status']")["class"]).to include("bg-amber-100")
    expect(approval_page.at_css("[data-group-approval-request-context]").text).to include("The first season ended", I18n.l(closed_at, format: :short))

    post admin_group_approvals_path(legacy_group)
    expect(legacy_group.reload).to be_active
    reapproval = legacy_group.lifecycle_events.reactivation_approved.sole
    expect(reapproval.actor).to eq(admin)

    get admin_group_path(legacy_group)
    page = Nokogiri::HTML(response.body)
    reactivation_request_entry = page.at_css("#group_operation_history [data-history-entry='reactivation_requested']")
    reactivation_approval_entry = page.at_css("#group_operation_history [data-history-entry='reactivation_approved']")
    expect(reactivation_request_entry.text).to include("재운영 신청")
    expect(reactivation_approval_entry.text).to include("재운영 승인", I18n.l(reapproval.created_at, format: :short))
  end

  it "does not promote a legacy application field into identity or lifecycle history" do
    legacy_group = Group.create!(
      group_admin: group_admin,
      name: "Legacy application",
      description: "Current description",
      group_type: :public_group,
      application_purpose: "Legacy purpose"
    )
    sign_in admin

    get admin_group_path(legacy_group)
    page = Nokogiri::HTML(response.body)

    expect(page.at_css("[data-field='group-description']").text).to include("Current description")
    expect(page.text).not_to include("Legacy purpose")
    expect(page.at_css("#group_operation_history").text).to include("기록된 운영 이력이 없습니다.")
    expect(page.at_css("#group_operation_history").text).not_to include("Legacy purpose")
  end

  it "does not promote legacy closure fields into identity or lifecycle history" do
    legacy_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Legacy closure", group_type: :public_group)
    legacy_group.update!(lifecycle_status: :inactive, closure_reason: "Legacy closure reason", closed_at: Time.current)
    legacy_group.update!(lifecycle_status: :pending_approval)
    sign_in admin

    get admin_group_path(legacy_group)
    page = Nokogiri::HTML(response.body)

    expect(page.at_css("#admin_group_identity").text).not_to include("이전 운영 종료 정보")
    expect(page.at_css("#admin_group_identity").text).not_to include("Legacy closure reason")
    expect(page.at_css("#group_operation_history").text).to include("기록된 운영 이력이 없습니다.")
    expect(page.at_css("#group_operation_history").text).not_to include("Legacy closure reason")
  end

  it "shows an approval-only opening stage for a legacy pending group" do
    legacy_group = Group.create!(group_admin: group_admin, name: "Legacy approval", group_type: :public_group, application_purpose: "Legacy purpose")
    sign_in admin

    post admin_group_approvals_path(legacy_group)
    approval = legacy_group.lifecycle_events.opening_approved.sole
    get admin_group_path(legacy_group)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#group_operation_history [data-history-entry='opening_requested']")).to be_nil
    opening_approval_entry = page.at_css("#group_operation_history [data-history-entry='opening_approved']")
    expect(opening_approval_entry.at_css("h3").text).to eq("개설 승인")
    expect(opening_approval_entry.text).to include(I18n.l(approval.created_at, format: :short))
  end

  it "shows read-only operations details for every group" do
    active_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Active club", group_type: :private_group)
    sign_in admin

    get admin_groups_path
    expect(response.body).to include(active_group.name, "상세")

    get admin_group_path(group)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(group.name, group.application_purpose, "운영 이력")
    expect(response.body).not_to include('data-history-entry="operations_closed"', "재활성화 요청", "수정하기")
  end

  it "presents Group identity, member count, operations, and history" do
    active_group = Group.create!(
      lifecycle_status: :active,
      group_admin:,
      name: "Operations overview club",
      group_type: :private_group,
      created_at: 2.days.ago
    )
    6.times do |index|
      member = User.create!(name: "Active preview #{index}", email: "active-overview-#{index}@example.com", password: "password123!")
      GroupMembership.create!(group: active_group, user: member, status: :active)
    end
    sign_in admin

    get admin_group_path(active_group)
    document = Nokogiri::HTML(response.body)
    identity = document.at_css("#admin_group_identity")

    expect(identity.text).to include(
      active_group.name,
      "비공개 동아리",
      "운영 중"
    )
    expect(identity.at_css("h1 a[href='#{group_path(active_group)}']").text).to eq(active_group.name)
    type_badge = identity.at_css("[data-group-type='private_group']")
    status_badge = identity.at_css("[data-field='current-status']")
    expect(type_badge.text.strip).to eq(I18n.t("groups.types.private_group"))
    expect(type_badge["class"]).to include("bg-violet-100")
    expect(status_badge.text.strip).to eq(I18n.t("groups.current_statuses.active"))
    expect(status_badge["class"]).to include("bg-emerald-100")
    expect(identity.text).not_to include("현재 상태:")
    admin_link = identity.at_css(%(a[data-group-admin-avatar][href="#{user_path(group_admin)}"]))
    expect(admin_link.at_css(%(img[alt="#{group_admin.name}"]))).to be_present
    expect(admin_link["title"]).to eq(I18n.t("groups.group_admin", name: group_admin.name))
    expect(admin_link["aria-label"]).to eq(I18n.t("groups.group_admin", name: group_admin.name))
    expect(admin_link.text.strip).to eq(group_admin.name)
    expect(identity.at_css("[data-group-identity-summary] [data-icon='users-round']")).to be_present
    expect(identity.at_css("[data-group-color]")["style"]).to include(active_group.brand_color_hex)
    expect(identity.at_css("[data-member-preview]")).to be_nil
    expect(identity.at_css("[data-field='active-member-count']").text.strip).to eq("회원 6명")
    member_management_links = document.css("a[href='#{group_members_path(active_group, context: "admin")}']")
    expect(member_management_links.one?).to be(true)
    expect(member_management_links.first.text.strip).to eq("회원 관리")
    expect(identity.css("[data-field='title-actions'] a").map { |link| [ link.text.strip, link["href"] ] }).to eq(
      [ [ "회원 관리", group_members_path(active_group, context: "admin") ], [ "활동", content_admin_group_path(active_group) ] ]
    )
    expect(identity.at_css("[data-field='created-at']")).to be_nil
    expect(identity.text).not_to include("생성 시각", I18n.l(active_group.created_at, format: :short))
    expect(document.at_css("[data-field='group-id'], [data-field='updated-at']")).to be_nil
    expect(document.text).not_to include("수정 시각")
    expect(document.at_css("#group_operation_moderation a[href='#{new_admin_group_operation_suspension_path(active_group)}']")).to be_present
    expect(document.at_css("#group_operation_moderation form")).to be_nil
    expect(document.at_css("#group_operation_history")).to be_present
    expect(document.at_css("#admin_group_content_timeline")).to be_nil
  end

  it "lets only a global admin suspend and restore active group operation with audited reasons" do
    allow(ActionController::Parameters).to receive(:action_on_unpermitted_parameters).and_return(:raise)
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Moderated club", group_type: :public_group)
    filters = { q: active_group.name, group_type: "public_group", status: "active", sort: "name", page: 2 }
    sign_in group_admin
    post admin_group_operation_suspensions_path(active_group), params: { moderation_action: { public_reason: "other", internal_note: "Hidden" } }
    expect(active_group.reload).to be_operation_active

    sign_in admin
    get admin_group_path(active_group)
    page = Nokogiri::HTML(response.body)
    moderation = page.at_css("#group_operation_moderation")
    expect(moderation.at_css("a[href='#{new_admin_group_operation_suspension_path(active_group)}']")).to be_present
    expect(moderation.at_css("form")).to be_nil
    active_status = moderation.at_css("[data-field='operation-current-status']")
    expect(active_status.text.strip).to eq(I18n.t("groups.current_statuses.active"))
    expect(active_status["class"]).to include("bg-emerald-100")

    get new_admin_group_operation_suspension_path(active_group, filters)
    suspension_page = Nokogiri::HTML(response.body)
    suspension_context = suspension_page.at_css("[data-group-action-context]")
    expect(suspension_context.text).to include(active_group.name, "동아리 관리자", group_admin.name)
    expect(suspension_context.at_css(%(img[alt="#{group_admin.name}"]))).to be_present
    expect(suspension_context.at_css("[data-group-type='public_group']")).to be_present
    expect(suspension_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
    expect(suspension_context.at_css("[data-field='current-status']")["class"]).to include("bg-emerald-100")
    suspend_form = suspension_page.at_css(%(form[action="#{admin_group_operation_suspensions_path(active_group, filters)}"]))
    reason_select = suspend_form.at_css('select[name="moderation_action[public_reason]"]')
    expect(reason_select.css("option").map { |option| option["value"] }.reject(&:blank?)).to eq(Group::SUSPENSION_REASONS)
    expect(reason_select.text).to include("반복적인 운영 정책 위반")
    expect(suspend_form.at_css('textarea[name="moderation_action[public_reason]"]')).to be_nil

    post admin_group_operation_suspensions_path(active_group, filters), params: {
      authenticity_token: "test-token",
      moderation_action: { public_reason: "repeated_policy_violations", internal_note: "Internal review" }
    }
    expect(response).to redirect_to(admin_group_path(active_group, filters))
    suspension = active_group.current_operation_suspension_action
    expect(active_group.reload).to be_operation_suspended

    get admin_group_path(active_group)
    page = Nokogiri::HTML(response.body)
    moderation = page.at_css("#group_operation_moderation")
    expect(moderation.at_css("a[href='#{new_admin_group_operation_restoration_path(active_group)}']")).to be_present
    expect(moderation.at_css("a[href='#{new_admin_group_operation_suspension_path(active_group)}']")).to be_nil
    expect(moderation.at_css("form")).to be_nil
    expect(page.at_css("#admin_group_identity [data-field='current-status']").text.strip).to eq("운영 정지")
    suspended_status = moderation.at_css("[data-field='operation-current-status']")
    expect(suspended_status.text.strip).to eq(I18n.t("groups.current_statuses.suspended"))
    expect(suspended_status["class"]).to include("bg-red-50")
    expect(moderation.text).not_to include("반복적인 운영 정책 위반", "Internal review")
    expect(page.at_css("#group_operation_history").text).to include("반복적인 운영 정책 위반", "Internal review")

    get new_admin_group_operation_restoration_path(active_group, filters)
    restoration_page = Nokogiri::HTML(response.body)
    restoration_context = restoration_page.at_css("[data-group-action-context]")
    expect(restoration_context.at_css(%(img[alt="#{group_admin.name}"]))).to be_present
    expect(restoration_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.suspended"))
    expect(restoration_context.at_css("[data-field='current-status']")["class"]).to include("bg-red-50")
    restore_form = restoration_page.at_css(%(form[action="#{admin_group_operation_restorations_path(active_group, filters)}"]))
    expect(restore_form.at_css('textarea[name="moderation_action[public_reason]"]')).to be_present
    expect(restore_form.at_css('select[name="moderation_action[public_reason]"]')).to be_nil
    expect(restore_form.at_css('label[for="moderation_action_public_reason"]').text).to eq("복구 사유")

    post admin_group_operation_restorations_path(active_group, filters), params: {
      expected_action_id: active_group.current_operation_suspension_action&.id,
      authenticity_token: "test-token",
      moderation_action: { public_reason: "Resolved", internal_note: "Verified" }
    }
    expect(response).to redirect_to(admin_group_path(active_group, filters))
    restore = ModerationAction.find_by!(reversal_of: suspension)
    expect(active_group.reload).to be_operation_active
    expect(restore).to have_attributes(action_type: "restore_group_operation", public_reason: "Resolved", internal_note: "Verified")

    returning_member = User.create!(name: "Returning", email: "operation-returning@example.com", password: "password123!")
    sign_in returning_member
    expect { post group_group_memberships_path(active_group) }.to change(GroupMembership, :count).by(1)
  end

  it "shows lifecycle stages and every platform action in one history across repeated cycles" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "History club", group_type: :public_group)
    active_group.lifecycle_events.create!(actor: group_admin, event_type: :opening_requested, detail: "Reading together")

    sign_in admin
    post admin_group_operation_suspensions_path(active_group), params: {
      moderation_action: { public_reason: "repeated_policy_violations", internal_note: "First review" }
    }
    first_suspension = active_group.current_operation_suspension_action

    post admin_group_operation_restorations_path(active_group), params: {
      expected_action_id: active_group.current_operation_suspension_action&.id,
      moderation_action: { public_reason: "Appeal accepted", internal_note: "Second review" }
    }
    restoration = ModerationAction.find_by!(reversal_of: first_suspension)

    sign_in admin
    post admin_group_operation_suspensions_path(active_group), params: {
      moderation_action: { public_reason: "other", internal_note: "Third review" }
    }
    second_suspension = active_group.current_operation_suspension_action

    get admin_group_path(active_group)
    page = Nokogiri::HTML(response.body)
    history = page.at_css("#group_operation_history")
    entries = history.css("[data-history-kind]")

    expect(page.css("h2").count { |heading| heading.text.strip == "운영 이력" }).to eq(1)
    expect(page.at_css("#group_lifecycle_history")).to be_nil
    expect(entries.map { |entry| entry["data-history-entry"] }).to eq(
      %w[suspend_group_operation restore_group_operation suspend_group_operation opening_requested]
    )
    expect(entries.map { |entry| entry["data-history-kind"] }).to eq(%w[platform platform platform lifecycle])
    second_suspension_entry, restoration_entry, first_suspension_entry, request_entry = entries
    expect(request_entry.text).to include("개설 신청", "Reading together")
    expect(request_entry.text).not_to include("동아리 운영", "운영 관리", "First review", "Appeal accepted", "Third review")
    expect(first_suspension_entry.text).to include(
      "운영 정지", "시스템 관리자", admin.name,
      I18n.l(first_suspension.created_at, format: :short), "반복적인 운영 정책 위반", "First review"
    )
    expect(first_suspension_entry.at_css("[data-history-detail='reason'] p.whitespace-pre-wrap").text.strip).to eq("반복적인 운영 정책 위반")
    expect(restoration_entry.text).to include(
      "운영 복구", "시스템 관리자", admin.name,
      I18n.l(restoration.created_at, format: :short), "Appeal accepted", "Second review"
    )
    expect(restoration_entry.at_css("[data-history-detail='reason'] p.whitespace-pre-wrap").text.strip).to eq("Appeal accepted")
    expect(second_suspension_entry.text).to include(
      "운영 정지", "시스템 관리자", admin.name,
      I18n.l(second_suspension.created_at, format: :short), "기타 운영 정책 위반", "Third review"
    )
    entries.first(3).each do |entry|
      expect(entry["class"].split).to include("border-amber-200", "bg-amber-50")
      expect(entry.at_css("[data-history-detail='reason']").parent["class"].split).to include("border-amber-300", "bg-white/70")
      expect(entry.at_css("[data-history-detail='memo']")["class"].split).to include("border-t", "border-amber-200")
      expect(entry.text).not_to include("운영 관리")
    end
    expect(request_entry["class"].split).to include("border-stone-200", "bg-white")
    expect(request_entry.at_css("[data-history-detail='application_purpose']").parent["class"].split).to include("border-stone-300", "bg-stone-50")
    expect(entries.first(3).map(&:text).join).not_to include("Reading together", "repeated_policy_violations")
  end

  it "shows the roles used for past operations after the actors change roles" do
    sign_in admin
    post admin_group_approvals_path(group)
    post admin_group_operation_suspensions_path(group), params: { moderation_action: { public_reason: "other" } }

    # Represent a historical role assignment without using an application role change.
    admin.update_column(:global_admin, false)
    group_admin.update_column(:global_admin, true)
    sign_in group_admin
    get admin_group_path(group)

    history = Nokogiri::HTML(response.body).at_css("#group_operation_history")
    expect(history.at_css('[data-history-entry="opening_requested"] [data-role-badge="group_admin"]').text).to eq("동아리 관리자")
    expect(history.at_css('[data-history-entry="opening_requested"] [data-history-actor]').text).to eq(group_admin.name)
    expect(history.at_css('[data-history-entry="opening_approved"] [data-role-badge="global_admin"]').text).to eq("시스템 관리자")
    expect(history.at_css('[data-history-entry="opening_approved"] [data-history-actor]').text).to eq(admin.name)
    expect(history.at_css('[data-history-entry="suspend_group_operation"] [data-role-badge="global_admin"]').text).to eq("시스템 관리자")
    expect(history.at_css('[data-history-entry="suspend_group_operation"] [data-history-actor]').text).to eq(admin.name)
  end

  it "orders operations newest first with the member history tie breakers" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ordered history", group_type: :public_group)
    base_time = Time.zone.local(2026, 1, 1, 12)
    active_group.lifecycle_events.create!(actor: admin, event_type: :opening_approved, created_at: base_time)
    active_group.lifecycle_events.create!(actor: admin, event_type: :operations_closed, detail: "Season ended", created_at: base_time + 2.hours)
    active_group.lifecycle_events.create!(actor: admin, event_type: :reactivation_approved, created_at: base_time + 3.hours)

    first_suspension = ModerationAction.create!(
      target: active_group, actor: admin, action_type: :suspend_group_operation,
      public_reason: "other", created_at: base_time + 1.hour
    )
    ModerationAction.create!(
      target: active_group, actor: admin, action_type: :restore_group_operation,
      public_reason: "Review complete", reversal_of: first_suspension, created_at: base_time + 2.hours
    )
    ModerationAction.create!(
      target: active_group, actor: admin, action_type: :suspend_group_operation,
      public_reason: "other", created_at: base_time + 2.hours
    )
    active_group.update!(operation_suspended_at: base_time + 2.hours)
    sign_in admin

    get admin_group_path(active_group)

    entries = Nokogiri::HTML(response.body).css("#group_operation_history [data-history-entry]")
    expect(entries.map { |entry| entry["data-history-entry"] }).to eq(
      %w[reactivation_approved suspend_group_operation restore_group_operation operations_closed suspend_group_operation opening_approved]
    )
    expect(entries.first.at_css("h3").text).to eq("재운영 승인")
    expect(entries.last.at_css("h3").text).to eq("개설 승인")
    closure_entry = entries.find { |entry| entry["data-history-entry"] == "operations_closed" }
    expect(closure_entry.at_css("h3").text).to eq("운영 종료")
    expect(closure_entry.text).to include("Season ended")
    expect(closure_entry.text).not_to include("Review complete")
    expect(entries.find { |entry| entry["data-history-entry"] == "restore_group_operation" }.text).not_to include("Season ended")
  end

  it "shows legacy free-text suspension reasons without changing them" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Legacy moderation", group_type: :public_group)
    active_group.update!(operation_suspended_at: Time.current)
    ModerationAction.create!(
      target: active_group,
      actor: admin,
      action_type: :suspend_group_operation,
      public_reason: "Legacy free-text reason",
      internal_note: "Legacy internal note"
    )
    sign_in admin

    get admin_group_path(active_group)

    page = Nokogiri::HTML(response.body)

    moderation = page.at_css("#group_operation_moderation")
    history = page.at_css("#group_operation_history")

    expect(moderation.text).not_to include("Legacy free-text reason", "Legacy internal note")
    expect(history.text).to include("Legacy free-text reason", "Legacy internal note")
    expect(history.at_css("[data-history-detail='reason'] p.whitespace-pre-wrap").text.strip)
      .to eq("Legacy free-text reason")
  end

  it "shows action titles and historical actor roles for direct closure and reactivation" do
    former_operator = User.create!(name: "Former operator", email: "historical-group-operator@example.com", password: "password123!")
    closed_at = opening_event.created_at.change(usec: 0) + 1.hour
    reactivated_at = closed_at + 1.hour
    GroupLifecycleEvent.insert_all!([
      { group_id: group.id, actor_id: former_operator.id, event_type: 10, detail: "Original closure reason", created_at: closed_at },
      { group_id: group.id, actor_id: former_operator.id, event_type: 9, detail: nil, created_at: reactivated_at }
    ])
    sign_in admin

    get admin_group_path(group)

    history = Nokogiri::HTML(response.body).at_css("#group_operation_history")
    reactivation, closure, opening = history.css("[data-history-entry]")
    expect(reactivation.at_css("h3").text).to eq("재운영")
    expect(closure.at_css("h3").text).to eq("운영 종료")
    expect(opening.at_css("h3").text).to eq("개설 신청")
    expect(reactivation.at_css("time")["datetime"]).to eq(reactivated_at.iso8601)
    expect(closure.at_css("time")["datetime"]).to eq(closed_at.iso8601)
    expect(closure.at_css("[data-history-detail='closure_reason']").text).to include("Original closure reason")
    [ reactivation, closure ].each do |entry|
      expect(entry.at_css("[data-history-actor]").text).to eq(former_operator.name)
      expect(entry.at_css("[data-role-badge='global_admin']").text).to eq("시스템 관리자")
    end
    expect(opening.at_css("[data-role-badge='group_admin']").text).to eq("동아리 관리자")
  end

  it "rolls back an invalid operation suspension audit" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Audit rollback", group_type: :public_group)
    sign_in admin

    post admin_group_operation_suspensions_path(active_group), params: { moderation_action: { public_reason: "" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(active_group.reload).to be_operation_active
    expect(ModerationAction.where(target: active_group, action_type: :suspend_group_operation)).to be_empty
  end

  it "searches by group or group admin and combines type and current status filters" do
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Hidden Reading Club", group_type: :private_group)
    sign_in admin

    get admin_groups_path, params: { q: group_admin.email, group_type: "private_group", status: "active" }
    expect(listed_group_ids).to eq([ private_group.id ])
    expect(Nokogiri::HTML(response.body).at_css("#group_#{private_group.id}").text).to include("비공개 동아리", "운영 중")

    get admin_groups_path, params: { q: "Pending club", status: "pending_approval" }
    expect(listed_group_ids).to eq([ group.id ])
  end

  it "labels public, approval, and private group types in the inventory" do
    approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Approval badge club", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private badge club", group_type: :private_group)
    sign_in admin

    get admin_groups_path
    document = Nokogiri::HTML(response.body)

    {
      group => [ "public_group", "공개 동아리", "bg-sky-100" ],
      approval_group => [ "approval_group", "승인 동아리", "bg-amber-100" ],
      private_group => [ "private_group", "비공개 동아리", "bg-violet-100" ]
    }.each do |record, (type, label, color)|
      badge = document.at_css("#group_#{record.id} [data-group-type='#{type}']")
      expect(badge.text.strip).to eq(label)
      expect(badge["class"]).to include(color)
    end
  end

  it "shows one current status derived from lifecycle and platform operation status" do
    normal_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Normal club", group_type: :public_group)
    suspended_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended club", group_type: :public_group, operation_suspended_at: Time.current)
    inactive_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Inactive club", group_type: :public_group)
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    reactivation_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Reactivation club", group_type: :public_group)
    reactivation_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    reactivation_group.update!(lifecycle_status: :pending_approval)
    sign_in admin

    get admin_groups_path

    document = Nokogiri::HTML(response.body)
    expect(document.at_css("select[name='operation_status']")).to be_nil
    expect(document.css("select[name='status'] option").map { |option| option.text.strip }).to eq(
      [ "전체", "승인 대기", "운영 중", "운영 종료", "재운영 승인 대기", "운영 정지", "개설 신청 거절", "개설 신청 취소" ]
    )
    {
      normal_group => [ "운영 중", "bg-emerald-100" ],
      suspended_group => [ "운영 정지", "bg-red-50" ],
      group => [ "승인 대기", "bg-amber-100" ],
      inactive_group => [ "운영 종료", "bg-stone-200" ],
      reactivation_group => [ "재운영 승인 대기", "bg-amber-100" ]
    }.each do |record, (label, color)|
      badge = document.at_css("#group_#{record.id} [data-field='group-name'] [data-field='current-status']")
      expect(badge.text.strip).to eq(label)
      expect(badge["class"]).to include(color)
    end
  end

  it "filters groups by the unified current status" do
    normal_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Normal filter club", group_type: :public_group)
    suspended_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended filter club", group_type: :public_group, operation_suspended_at: Time.current)
    inactive_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Inactive filter club", group_type: :public_group)
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    reactivation_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Reactivation filter club", group_type: :public_group)
    reactivation_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    reactivation_group.update!(lifecycle_status: :pending_approval)
    sign_in admin

    get admin_groups_path, params: { status: "active" }
    expect(listed_group_ids).to eq([ normal_group.id ])

    get admin_groups_path, params: { status: "suspended" }
    expect(listed_group_ids).to eq([ suspended_group.id ])

    get admin_groups_path, params: { status: "inactive" }
    expect(listed_group_ids).to eq([ inactive_group.id ])

    get admin_groups_path, params: { status: "reactivation_pending" }
    expect(listed_group_ids).to eq([ reactivation_group.id ])

    get admin_groups_path, params: { q: "Pending club", status: "pending_approval" }
    expect(listed_group_ids).to eq([ group.id ])
  end

  it "preserves current status across inventory detail navigation" do
    allow(ActionController::Parameters).to receive(:action_on_unpermitted_parameters).and_return(:raise)
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Navigation club", group_type: :public_group)
    inventory_params = {
      q: "Navigation club",
      group_type: "public_group",
      status: "active",
      sort: "name",
      page: 1,
      per_page: 50
    }
    sign_in admin

    get admin_groups_path, params: inventory_params

    detail_path = admin_group_path(active_group, inventory: inventory_params)
    document = Nokogiri::HTML(response.body)
    detail_link = document.at_css("#group_#{active_group.id} a[href^='#{admin_group_path(active_group)}?']")
    content_link = document.at_css("#group_#{active_group.id} a[href^='#{content_admin_group_path(active_group)}?']")

    [ detail_link, content_link ].each do |link|
      expect(link).to be_present
      query = Rack::Utils.parse_nested_query(URI.parse(link["href"]).query)
      expected_params = inventory_params.stringify_keys.transform_values(&:to_s)
      expect(query).to eq("inventory" => expected_params)
    end

    get content_link["href"]
    activity_document = Nokogiri::HTML(response.body)
    expect(activity_document.at_css("select[name='per_page'] option[selected]")["value"]).to eq("30")
    expect(activity_document.at_css("a[data-back-link]")["href"]).to eq(admin_groups_path(inventory_params))

    get detail_path

    detail_document = Nokogiri::HTML(response.body)
    back_link = detail_document.at_css("a[href='#{admin_groups_path(inventory_params)}']")
    expect(back_link["href"]).to eq(admin_groups_path(inventory_params))
    expect(detail_document.css("a[href='#{admin_groups_path(inventory_params)}']").one?).to be(true)
    expect(detail_document.at_css("a[href='#{content_admin_group_path(active_group, inventory: inventory_params)}']")).to be_present

    context = { inventory: inventory_params.merge(per_page: 50), content: "comments", content_q: "Search", all_page: 2, per_page: 100 }
    get content_admin_group_path(active_group), params: context

    expect(response).to have_http_status(:ok)
    content_document = Nokogiri::HTML(response.body)
    expect(content_document.at_css("a[data-back-link]")["href"]).to eq(admin_groups_path(context[:inventory]))
    expect(content_document.at_css(%(a[href="#{admin_group_path(active_group, context)}"]))).to be_present

    get content_admin_group_path(active_group, per_page: 100)
    activity_document = Nokogiri::HTML(response.body)
    expect(activity_document.at_css("a[data-back-link]")["href"]).to eq(admin_groups_path)
    get activity_document.at_css("#admin_group_identity a[href^='#{admin_group_path(active_group)}?']")["href"]
    detail_document = Nokogiri::HTML(response.body)
    expect(detail_document.at_css("a[data-back-link]")["href"]).to eq(admin_groups_path)
    expect(detail_document.at_css("a[href='#{content_admin_group_path(active_group, content: 'all', per_page: 100)}']")).to be_present
  end

  it "applies whitelisted sorts and ignores invalid values" do
    older = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Aged club", group_type: :approval_group, created_at: 5.days.ago)
    sign_in admin

    get admin_groups_path, params: { sort: "name" }
    expect(listed_group_ids.first).to eq(older.id)
    get admin_groups_path, params: { sort: "oldest" }
    expect(listed_group_ids.first).to eq(older.id)
    get admin_groups_path, params: { sort: "recent" }
    expect(listed_group_ids.first).to eq(group.id)
    get admin_groups_path, params: { sort: "updated" }
    expect(listed_group_ids.first).to eq(group.id)
    get admin_groups_path, params: { sort: "invalid", group_type: "invalid", from: "ignored", to: "ignored", page: "invalid" }
    expect(response).to have_http_status(:ok)
  end

  it "paginates the unified inventory and preserves query parameters" do
    50.times { |index| Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Paged club #{index}", group_type: :public_group) }
    sign_in admin

    get admin_groups_path, params: { q: "club", page: 2 }
    expect(listed_group_ids.size).to eq(21)
    expect(response.body).to include("q=club", "page=1")
  end

  it "shows private metadata to global admins without changing ordinary private access" do
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private metadata", group_type: :private_group)
    ordinary_user = User.create!(name: "Ordinary", email: "ordinary-private@example.com", password: "password123!")

    sign_in admin
    get admin_groups_path, params: { q: "Private metadata" }
    expect(listed_group_ids).to eq([ private_group.id ])

    get admin_group_path(private_group)
    expect(response.body).to include(group_members_path(private_group), "회원 관리")

    sign_in ordinary_user
    get group_path(private_group)
    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
  end

  it "does not grant group_admin lifecycle actions through global admin status" do
    active_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Group admin only", group_type: :public_group)
    inactive_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Closed group_admin only", group_type: :public_group)
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    sign_in admin

    get edit_group_path(active_group)
    expect(response).to redirect_to(root_path)
    patch group_path(active_group), params: { group: { name: "Admin edit" } }
    expect(response).to redirect_to(root_path)
    get new_group_closure_path(active_group)
    expect(response).to redirect_to(root_path)
    post group_closures_path(active_group), params: { group: { closure_reason: "Admin close" } }
    expect(response).to redirect_to(root_path)
    get new_group_reactivation_request_path(inactive_group)
    expect(response).to redirect_to(root_path)
    post group_reactivation_requests_path(inactive_group)
    expect(response).to redirect_to(root_path)

    expect(active_group.reload.name).to eq("Group admin only")
    expect(active_group).to be_active
    expect(inactive_group.reload).to be_inactive
  end

  it "shows only the Group's content as dense post threads with authors and direct links" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Content group", group_type: :private_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other content group", group_type: :public_group)
    member = User.create!(name: "A member with a long display name", email: "group-content-member@example.com", password: "password123!")
    book = Book.create!(title: "Group content book", authors_text: "Author")
    general = group_admin.jjaeks.create!(group: active_group, content: "GROUP_GENERAL_CONTENT")
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group: active_group, content: "GROUP_BOOK_CONTENT")
    comment = general.comments.create!(user: member, content: "GROUP_COMMENT_CONTENT")
    deleted = member.jjaeks.create!(group: active_group, content: "GROUP_DELETED_CONTENT")
    deleted_comment = deleted.comments.create!(user: group_admin, content: "COMMENT_ON_DELETED_GROUP_CONTENT")
    deleted.destroy_or_tombstone!
    deleted.update_columns(content: "GROUP_DELETED_BODY_RESIDUE")
    hidden = member.jjaeks.create!(group: active_group, content: "GROUP_HIDDEN_CONTENT")
    Jjaeks::Hide.new(hidden, actor: admin, public_reason: "other", internal_note: "GROUP_INTERNAL_HIDE_NOTE").call!
    hidden_comment = general.comments.create!(user: member, content: "GROUP_HIDDEN_COMMENT_CONTENT")
    Comments::Hide.new(hidden_comment, actor: admin, public_reason: "other").call!
    other_jjaek = group_admin.jjaeks.create!(group: other_group, content: "OTHER_GROUP_CONTENT")
    sign_in admin

    get admin_group_path(active_group)

    detail = Nokogiri::HTML(response.body)
    expect(detail.at_css("#admin_group_content_timeline")).to be_nil
    expect(detail.at_css("a[href='#{content_admin_group_path(active_group)}']").text.strip).to eq("활동")

    get content_admin_group_path(active_group)

    document = Nokogiri::HTML(response.body)
    identity = document.at_css("#admin_group_identity")
    controls = document.at_css("#admin_group_activity_controls")
    expect(identity).to be_present
    expect(controls).to be_present
    expect(identity.at_css("h1 a[href='#{group_path(active_group)}']").text).to eq(active_group.name)
    expect(identity.at_css("[data-group-type='private_group']").text.strip).to eq("비공개 동아리")
    expect(identity.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    expect(identity.text).not_to include(I18n.t("admin.groups.fields.created"))
    manager = identity.at_css("a[data-group-admin-avatar][href='#{user_path(group_admin)}']")
    expect(manager["title"]).to eq(I18n.t("groups.group_admin", name: group_admin.name))
    expect(manager.text.strip).to eq(group_admin.name)
    expect(manager.at_css("img")["alt"]).to eq(group_admin.name)
    expect(manager.at_css("img")["class"]).to eq(detail.at_css("#admin_group_identity [data-group-admin-avatar] img")["class"])
    expect(identity.at_css("[data-member-preview]")).to be_nil
    expect(identity.css("[data-field='title-actions'] a").map { |link| [ link.text.strip, link["href"] ] }).to eq(
      [ [ "상세", admin_group_path(active_group) ], [ "회원 관리", group_members_path(active_group, context: "admin") ] ]
    )
    expect(document.at_css("main a[data-back-link='true'][href='#{admin_groups_path}']").text.strip).to eq("동아리 관리로")
    expect(controls.at_css("h2").text.strip).to eq("동아리 활동")
    expect(controls.text).not_to include("이 동아리의 게시물별로 댓글 문맥을 함께 확인합니다.")
    expect(controls.text).to include("스레드 4건")
    expect(controls.css("span").map { |label| label.text.strip }).to include("유형")
    expect(controls.at_css("form")).to be_present
    expect(controls.at_css("input[type='submit']")["value"]).to eq("검색")
    expect(controls.css("a").map { |link| link.text.strip }).to include("조건 초기화")
    timeline = document.at_css("#admin_group_content_timeline")
    expect(timeline.at_css("form")).to be_nil
    expect(timeline.css("th").map { |header| header.text.strip }).to eq(
      [ "유형", "작성자", "본문", "상태", "작성 시각", "작업" ]
    )

    general_thread = timeline.at_css("tbody[data-thread-id='#{general.id}']")
    book_thread = timeline.at_css("tbody[data-thread-id='#{book_jjaek.id}']")
    deleted_thread = timeline.at_css("tbody[data-thread-id='#{deleted.id}']")
    hidden_thread = timeline.at_css("tbody[data-thread-id='#{hidden.id}']")
    expect([ general_thread, book_thread, deleted_thread, hidden_thread ]).to all(be_present)
    expect(general_thread.css("tr").map { |row| row["id"] }).to eq(
      [
        "group_timeline_jjaek_#{general.id}",
        "group_timeline_comment_#{comment.id}",
        "group_timeline_comment_#{hidden_comment.id}"
      ]
    )
    expect(book_thread.css("tr").map { |row| row["id"] }).to eq([ "group_timeline_jjaek_#{book_jjaek.id}" ])

    general_row = timeline.at_css("#group_timeline_jjaek_#{general.id}")
    book_row = timeline.at_css("#group_timeline_jjaek_#{book_jjaek.id}")
    comment_row = timeline.at_css("#group_timeline_comment_#{comment.id}")
    deleted_row = timeline.at_css("#group_timeline_jjaek_#{deleted.id}")
    deleted_comment_row = timeline.at_css("#group_timeline_comment_#{deleted_comment.id}")
    [ [ general_row, group_admin ], [ book_row, member ], [ comment_row, member ] ].each do |row, author|
      author_cell = row.at_css("[data-field='author']")
      expect(author_cell.at_css("img")['alt']).to eq(author.name)
      author_link = author_cell.at_css("a[href='#{admin_user_path(author)}']")
      expect(author_link.text.strip).to eq(author.name)
      expect(author_link["class"]).to include("truncate")
      expect(author_link["title"]).to eq(author.name)
    end
    expect(general_row.at_css("[data-field='reference']")).to be_nil
    expect(general_row["data-thread-row"]).to eq("root")
    expect(general_row.at_css("td [data-thread-connector]")).to be_nil
    expect(general_row.at_css("[data-activity-kind='group_general']").text.strip).to eq("동아리짹")
    expect(general_row.at_css("[data-activity-kind='group_general']")["class"]).to include("bg-emerald-100")
    expect(general_row.at_css("td").text.strip).to eq("동아리짹")
    expect(general_row.at_css("[data-field='body']").text).not_to include(active_group.name)
    expect(general_row.at_css("a[href='#{admin_user_path(group_admin)}']")).to be_present
    expect(book_row.at_css("[data-activity-kind='group_general']").text.strip).to eq("동아리짹")
    expect(book_row.at_css("[data-activity-kind='group_general']")["class"]).to include("bg-emerald-100")
    expect(book_row.at_css("[data-field='metadata']").text.strip).to eq(book.title)
    expect(book_row.at_css("[data-field='body']").text).not_to include(active_group.name)
    expect(book_row.text).not_to include("책 1권 첨부")
    expect(book_row.at_css("a[href='#{book_path(book)}']")).to be_nil
    expect(book_row.at_css("a[href='#{admin_user_path(member)}']")).to be_present
    expect(comment_row.at_css("[data-field='reference']")).to be_nil
    expect(comment_row.at_css("[data-field='metadata']").text).to include("#{group_admin.name} : #{general.content}")
    expect(comment_row["data-thread-row"]).to eq("comment")
    expect(comment_row.at_css("td")["class"]).to include("px-4")
    expect(comment_row.at_css("td:first-child [data-thread-connector]")).to be_present
    expect(comment_row.at_css("[data-activity-kind='comments']").text.strip).to eq("댓글")
    expect(comment_row.at_css("[data-activity-kind='comments']")["class"]).to include("bg-amber-100")
    expect(comment_row.at_css("a[href='#{admin_user_path(member)}']")).to be_present
    expect(comment_row.at_css("[data-field='status']").text.strip).to eq("정상")
    expect(comment_row.at_css("[data-field='status'] span")["class"]).to include("bg-emerald-100")
    expect(general_row.at_css("[data-field='status']").text.strip).to eq("정상")
    expect(general_row.at_css("[data-field='status'] span")["class"]).to include("bg-emerald-100")
    expect(deleted_row.at_css("[data-field='body']").text.strip).to eq(I18n.t("content_inventory.deleted"))
    expect(deleted_row.at_css("[data-field='metadata']")).to be_nil
    expect(deleted_row.at_css("[data-field='status']").text.strip).to eq("삭제됨")
    expect(deleted_row.at_css("[data-field='status'] span")["class"]).to include("bg-stone-200")
    expect(timeline.at_css("#group_timeline_jjaek_#{hidden.id} [data-field='status']").text.strip).to eq("숨김")
    expect(timeline.at_css("#group_timeline_jjaek_#{hidden.id} [data-field='status'] span")["class"]).to include("bg-red-100")
    expect(timeline.at_css("#group_timeline_comment_#{hidden_comment.id} [data-field='status']").text.strip).to eq("숨김")
    expect(timeline.at_css("#group_timeline_comment_#{hidden_comment.id} [data-field='status'] span")["class"]).to include("bg-red-100")
    expect(deleted_comment_row.at_css("[data-field='reference']")).to be_nil
    expect(deleted_row.at_css("[data-action-slot='moderation'] a")).to be_nil
    expect(general_row.css("[data-content-action-grid] > [data-action-slot]").map { |slot| slot["data-action-slot"] }).to eq(%w[direct history moderation])
    expect(general_row.at_css("[data-action-slot='history'] a")).to be_nil
    expect(general_row.at_css("[data-action-slot='moderation'] a[href='#{new_admin_jjaek_hide_path(general, return_to: 'admin_group_content')}']")).to be_present
    hidden_row = timeline.at_css("#group_timeline_jjaek_#{hidden.id}")
    expect(hidden_row.at_css("[data-action-slot='history'] a[href$='#admin_moderation_history_section']")).to be_present
    expect(hidden_row.at_css("[data-action-slot='moderation'] a[href='#{new_admin_jjaek_restoration_path(hidden, return_to: 'admin_group_content')}']")).to be_present
    expect(timeline.text).not_to include(other_jjaek.content)
    expect(response.body).not_to include("GROUP_DELETED_BODY_RESIDUE", "GROUP_INTERNAL_HIDE_NOTE")
    expect(book_row.at_css("a[href='#{jjaek_path(book_jjaek, return_to: content_admin_group_path(active_group))}']")).to be_present
    comment_anchor = ActionView::RecordIdentifier.dom_id(comment)
    expect(comment_row.at_css("a[href='#{jjaek_path(general, anchor: comment_anchor, return_to: content_admin_group_path(active_group))}']")).to be_present

    table_threads = timeline.css("tbody[data-thread-id]")
    mobile_threads = timeline.css("#admin_group_content_cards > li[data-mobile-thread-id]")
    expect(mobile_threads.map { |thread| thread["data-mobile-thread-id"] }).to eq(table_threads.map { |thread| thread["data-thread-id"] })
    mobile_threads.zip(table_threads).each do |mobile_thread, table_thread|
      cards = mobile_thread.css("ol > li")
      rows = table_thread.css("tr")
      expect(cards.map { |card| card["id"].sub("group_timeline_card_", "group_timeline_") }).to eq(rows.map { |row| row["id"] })
      cards.zip(rows).each do |card, row|
        %w[body status].each do |field|
          expect(card.at_css("[data-field='#{field}']").text.squish).to eq(row.at_css("[data-field='#{field}']").text.squish)
        end
        expect(card.at_css("[data-field='actions'] a")["href"]).to eq(row.at_css("[data-field='actions'] a")["href"])
      end
    end
    comment_card = timeline.at_css("#group_timeline_card_comment_#{comment.id}")
    expect(comment_card.at_css("header time + [data-field='status']").text.strip).to eq(I18n.t("content_statuses.active"))
    expect(comment_card.at_css("[data-field='author'] img")["alt"]).to eq(member.name)
    expect(comment_card.at_css("[data-field='author'] a")["href"]).to eq(admin_user_path(member))
    expect(comment_card.at_css("[data-field='author'] a.truncate").text.strip).to eq(member.name)
    expect(comment_card.at_css("[data-field='author'] a")["title"]).to eq(member.name)
    expect(comment_card["data-thread-reply"]).to eq("true")

    navigation = controls.at_css("nav[aria-label='유형']")
    expect(navigation.css("a").map { |link| link.text.strip }).to eq([ "전체", "동아리짹", "다시짹", "댓글" ])
    expect(navigation.at_css("a[aria-current='page']").text.strip).to eq("전체")
    expect(navigation.text).to include("다시짹")

    expect(document.at_css("a[href='#{admin_group_path(active_group)}']")).to be_present
  end

  it "keeps the existing global admin inventory scope for inactive private Group threads" do
    inactive_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Inactive private threads", group_type: :private_group)
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    root = group_admin.jjaeks.create!(group: inactive_group, content: "INACTIVE_PRIVATE_ROOT")
    comment = root.comments.create!(user: group_admin, content: "INACTIVE_PRIVATE_COMMENT")
    sign_in admin

    get content_admin_group_path(inactive_group)

    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.at_css("#admin_group_identity h1 a[href='#{group_path(inactive_group)}']").text).to eq(inactive_group.name)
    thread = document.at_css("#admin_group_content_timeline tbody[data-thread-id='#{root.id}']")
    expect(thread.css("tr").map { |row| row["id"] }).to eq(
      [ "group_timeline_jjaek_#{root.id}", "group_timeline_comment_#{comment.id}" ]
    )
  end

  it "returns admin hide, restore and cancel to the original activity filters and inventory context" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Moderated club")
    root = group_admin.jjaeks.create!(group: active_group, content: "Review target post")
    comment = root.comments.create!(user: group_admin, content: "Review target comment")
    own_comment = root.comments.create!(user: admin, content: "Review own comment")
    filters = { content_q: "Review", content_status: "active", content_sort: "oldest", all_page: "2", per_page: "50",
      inventory: { q: "Moderated", status: "active", sort: "name", page: "3", per_page: "100" } }
    sign_in admin

    { "group" => root, "comments" => comment }.each do |section, record|
      selection = filters.merge(content: section)
      list_path = content_admin_group_path(active_group, selection)
      get content_admin_group_path(active_group, selection.merge(redirect_url: "https://example.invalid/elsewhere"))
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#group_timeline_comment_#{own_comment.id} [data-action-slot='moderation'] a")).to be_nil if section == "comments"
      row = "#group_timeline_#{record.class.name.downcase}_#{record.id}"
      get page.at_css("#{row} [data-action-slot='moderation'] a")["href"]
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("a[data-back-link]")["href"]).to eq(list_path)
      expect(page.at_css("a[data-back-link]").text.strip).to eq(I18n.t("content_inventory.actions.back_to_activity"))
      expect(page.css("a[href='#{list_path}']").size).to be >= 2
      post page.at_css("form[action*='/hides']")["action"], params: { moderation_action: { public_reason: "other" } }
      expect(response).to redirect_to(list_path)
      expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.hidden"))
      expect(record.reload).to be_hidden

      restore_path = content_admin_group_path(active_group, selection.merge(content_status: "hidden"))
      get restore_path
      get Nokogiri::HTML(response.body).at_css("#{row} [data-action-slot='moderation'] a")["href"]
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("a[data-back-link]")["href"]).to eq(restore_path)
      post page.at_css("form[action*='/restorations']")["action"], params: { expected_action_id: record.current_hide_action.id,
        moderation_action: { public_reason: "Reviewed" } }
      expect(response).to redirect_to(restore_path)
      expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.restored"))
      expect(record.reload).not_to be_hidden
    end

    get new_admin_jjaek_hide_path(root), params: { return_to: "https://example.invalid/elsewhere" }
    expect(Nokogiri::HTML(response.body).at_css("a[data-back-link]")["href"]).to eq(jjaek_path(root))
  end

  it "orders threads by latest activity and comments oldest-first below the root" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Ordered threads", group_type: :public_group)
    base_time = 1.day.ago
    thread_a = group_admin.jjaeks.create!(group: active_group, content: "THREAD_A_ROOT", created_at: base_time)
    thread_a_comment_1 = thread_a.comments.create!(user: group_admin, content: "THREAD_A_COMMENT_1", created_at: base_time + 1.hour)
    thread_a_comment_2 = thread_a.comments.create!(user: group_admin, content: "THREAD_A_COMMENT_2", created_at: base_time + 3.hours)
    thread_b = group_admin.jjaeks.create!(group: active_group, content: "THREAD_B_ROOT", created_at: base_time + 2.hours)
    thread_b.comments.create!(user: group_admin, content: "THREAD_B_COMMENT", created_at: base_time + 150.minutes)
    thread_c = group_admin.jjaeks.create!(group: active_group, content: "THREAD_C_ROOT", created_at: base_time + 90.minutes)
    sign_in admin

    get content_admin_group_path(active_group), params: { content_sort: "recent" }
    document = Nokogiri::HTML(response.body)
    timeline = document.at_css("#admin_group_content_timeline")
    expect(timeline.css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq(
      [ thread_a.id, thread_b.id, thread_c.id ]
    )
    expect(timeline.at_css("tbody[data-thread-id='#{thread_a.id}']").css("tr").map { |row| row["id"] }).to eq(
      [
        "group_timeline_jjaek_#{thread_a.id}",
        "group_timeline_comment_#{thread_a_comment_1.id}",
        "group_timeline_comment_#{thread_a_comment_2.id}"
      ]
    )
    expect(timeline.at_css("tbody[data-thread-id='#{thread_c.id}']").css("tr").map { |row| row["id"] }).to eq(
      [ "group_timeline_jjaek_#{thread_c.id}" ]
    )

    get content_admin_group_path(active_group), params: { content_sort: "oldest" }
    oldest_document = Nokogiri::HTML(response.body)
    expect(oldest_document.css("#admin_group_content_timeline tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq(
      [ thread_c.id, thread_b.id, thread_a.id ]
    )
  end

  it "uses one requote badge for either source context without repeating Group names in content rows" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Badge club", group_type: :public_group)
    sources = [
      group_admin.jjaeks.create!(content: "PERSONAL_QUOTE_SOURCE"),
      group_admin.jjaeks.create!(group:, content: "GROUP_QUOTE_SOURCE")
    ]
    posts = sources.map do |source|
      group_admin.jjaeks.create!(group:, quoted_jjaek: source, content: "GROUP_REQUOTE_BODY")
    end
    sign_in admin

    get content_admin_group_path(group)

    document = Nokogiri::HTML(response.body)
    posts.zip(sources).each do |post, source|
      row = document.at_css("#group_timeline_jjaek_#{post.id}")
      expect(row.css("[data-activity-kind]").map { |badge| badge.text.strip }).to eq([ "다시짹" ])
      expect(row.at_css("td").text.strip).to eq("다시짹")
      expect(row.at_css("[data-field='metadata']").text.strip).to eq("#{group_admin.name} : #{source.content}")
      expect(row.at_css("[data-field='body']").text).not_to include(group.name)
      expect(row.at_css("[data-field='actions'] a")["href"])
        .to eq(jjaek_path(post, return_to: content_admin_group_path(group)))
    end

    get content_admin_group_path(group), params: { content: "requote" }
    requote_document = Nokogiri::HTML(response.body)
    expect(requote_document.css("tbody tr").map { |row| row["id"] }).to match_array(posts.map { |post| "group_timeline_jjaek_#{post.id}" })
    get content_admin_group_path(group), params: { content: "group" }
    expect(Nokogiri::HTML(response.body).css("tbody tr").map { |row| row["id"] }).to eq([ "group_timeline_jjaek_#{sources.last.id}" ])

    get admin_group_path(group)
    identity = Nokogiri::HTML(response.body).at_css("#admin_group_identity")
    expect(identity.at_css("[data-field='latest-activity']")).to be_nil
    expect(identity.at_css("a[href='#{content_admin_group_path(group)}']")).to be_present

    get admin_groups_path
    list_activity = Nokogiri::HTML(response.body).at_css("#group_#{group.id} [data-field='latest-activity']")
    expect(list_activity.css("[data-activity-kind]").map { |badge| badge.text.strip }).to eq([ "다시짹" ])
    expect(list_activity.at_css("[data-activity-kind='requote']")["class"]).to include("bg-violet-100")
    expect(list_activity.at_css("[data-field='group-name']").text).to eq(group.name)
  end

  it "truncates long Group thread rows without changing direct links" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Excerpt club", group_type: :public_group)
    long_content = "LONG_GROUP_EXCERPT_#{'가' * 150}"
    source = group_admin.jjaeks.create!(group: active_group, content: long_content)
    comment = source.comments.create!(user: group_admin, content: long_content)
    sign_in admin

    get content_admin_group_path(active_group)
    document = Nokogiri::HTML(response.body)
    source_row = document.at_css("#group_timeline_jjaek_#{source.id}")
    comment_row = document.at_css("#group_timeline_comment_#{comment.id}")

    [ source_row, comment_row ].each do |row|
      body = row.at_css("[data-field='excerpt']").text.strip
      expect(body).to include("[...]")
      expect(body.length).to be <= 140
      expect(body).not_to include(long_content)
    end

    expect(comment_row.at_css("[data-field='reference']")).to be_nil
    expect(comment_row.at_css("a[href='#{admin_user_path(group_admin)}']")).to be_present
    expect(source_row.at_css("a[href='#{jjaek_path(source, return_to: content_admin_group_path(active_group))}']")).to be_present
    comment_anchor = ActionView::RecordIdentifier.dom_id(comment)
    expect(comment_row.at_css("a[href='#{jjaek_path(source, anchor: comment_anchor, return_to: content_admin_group_path(active_group))}']")).to be_present
  end

  it "filters Group content and preserves filters across navigation" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Filtered content group", group_type: :public_group)
    member = User.create!(name: "Filter member", email: "filter-member@example.com", password: "password123!")
    book = Book.create!(title: "Filtered content book", authors_text: "Author")
    general = group_admin.jjaeks.create!(group: active_group, content: "FILTER_GROUP_GENERAL")
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group: active_group, content: "FILTER_GROUP_BOOK")
    comment = general.comments.create!(user: member, content: "FILTER_GROUP_COMMENT")
    hidden_jjaek = member.jjaeks.create!(group: active_group, content: "FILTER_GROUP_HIDDEN_JJAEK")
    Jjaeks::Hide.new(hidden_jjaek, actor: admin, public_reason: "other").call!
    hidden_comment = general.comments.create!(user: member, content: "FILTER_GROUP_HIDDEN_COMMENT")
    Comments::Hide.new(hidden_comment, actor: admin, public_reason: "other").call!
    deleted = member.jjaeks.create!(group: active_group, content: "FILTER_GROUP_DELETED")
    preservation_comment = deleted.comments.create!(user: group_admin, content: "PRESERVE_FILTER_GROUP_DELETED")
    deleted.destroy_or_tombstone!
    sign_in admin

    get content_admin_group_path(active_group)
    filter_document = Nokogiri::HTML(response.body)
    admin_search = I18n.t("content_inventory.filters.admin_search")
    expect(filter_document.at_css("input[name='content_q'][aria-label='#{admin_search}'][placeholder='#{admin_search}']")).to be_present
    expect(filter_document.at_css("select[name='content_status']")).to be_present
    expect(filter_document.css("select[name='content_status'] option").map { |option| option.text.strip }).to eq(
      [ "전체", "정상", "숨김", "삭제됨" ]
    )
    expect(filter_document.at_css("select[name='content_sort']")).to be_present
    expect(filter_document.at_css("select[name='kind'], select[name='location']")).to be_nil

    {
      { content_q: "filter-member@example.com" } => [ general, book_jjaek, hidden_jjaek, deleted ],
      { content_status: "active" } => [ general, book_jjaek, deleted ],
      { content_status: "hidden" } => [ general, hidden_jjaek ],
      { content_status: "deleted" } => [ deleted ],
      { content_q: "FILTER_GROUP_HIDDEN_COMMENT", content_status: "active" } => [],
      { content_q: "FILTER_GROUP_GENERAL", content_status: "hidden" } => [],
      { content_q: "PRESERVE_FILTER_GROUP_DELETED", content_status: "deleted" } => [],
      { content_q: "FILTER_GROUP_HIDDEN_COMMENT", content_status: "hidden" } => [ general ],
      { content_q: "FILTER_GROUP_HIDDEN_JJAEK", content_status: "hidden" } => [ hidden_jjaek ]
    }.each do |filters, expected_roots|
      get content_admin_group_path(active_group), params: filters
      document = Nokogiri::HTML(response.body)
      threads = document.css("#admin_group_content_timeline tbody[data-thread-id]")
      expect(threads.map { |thread| thread["data-thread-id"].to_i }).to match_array(expected_roots.map(&:id))
      expect(document.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.all", count: expected_roots.size))
      expect(document.css("#admin_group_content_timeline th").map { |header| header.text.strip }).to eq(
        [ "유형", "작성자", "본문", "상태", "작성 시각", "작업" ]
      )
      active_content = filters.fetch(:content, "all")
      expect(document.at_css("#admin_group_activity_controls nav a[aria-current='page']")["href"]).to include("content=#{active_content}")
    end

    {
      { content: "group" } => [ general, book_jjaek, hidden_jjaek, deleted ],
      { content: "group", content_q: "FILTER_GROUP_BOOK" } => [ book_jjaek ],
      { content: "group", content_q: "group_book", content_status: "active" } => [ book_jjaek ],
      { content: "group", content_q: "FILTER_GROUP_COMMENT" } => [],
      { content: "comments" } => [ comment, hidden_comment, preservation_comment ],
      { content: "comments", content_q: "FILTER_GROUP", content_status: "active" } => [ comment, preservation_comment ],
      { content: "comments", content_q: "FILTER_GROUP", content_status: "hidden" } => [ hidden_comment ],
      { content: "comments", content_q: "FILTER_GROUP_GENERAL" } => [],
      { content: "comments", content_status: "deleted" } => []
    }.each do |filters, expected_items|
      get content_admin_group_path(active_group), params: filters
      document = Nokogiri::HTML(response.body)
      rows = document.css("#admin_group_content_timeline tbody tr")
      expect(rows.map { |row| row["id"] }).to match_array(expected_items.map { |item| "group_timeline_#{item.class.name.downcase}_#{item.id}" })
      expect(document.css("[data-thread-id], [data-thread-connector], [data-thread-reply]")).to be_empty
      expect(document.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.#{filters[:content]}", count: expected_items.size))
    end

    get content_admin_group_path(active_group), params: { content_q: "FILTER_GROUP_COMMENT", content_status: "active" }
    search_document = Nokogiri::HTML(response.body)
    expect(search_document.css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq([ general.id ])
    expect(search_document.at_css("tbody[data-thread-id='#{general.id}']").css("tr").map { |row| row["id"] }).to eq(
      [
        "group_timeline_jjaek_#{general.id}",
        "group_timeline_comment_#{comment.id}",
        "group_timeline_comment_#{hidden_comment.id}"
      ]
    )

    get content_admin_group_path(active_group), params: { content_status: "hidden" }
    hidden_document = Nokogiri::HTML(response.body)
    expect(hidden_document.css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to match_array(
      [ general.id, hidden_jjaek.id ]
    )
    expect(hidden_document.at_css("tbody[data-thread-id='#{general.id}']").css("tr").map { |row| row["id"] }).to eq(
      [
        "group_timeline_jjaek_#{general.id}",
        "group_timeline_comment_#{comment.id}",
        "group_timeline_comment_#{hidden_comment.id}"
      ]
    )

    get content_admin_group_path(active_group), params: {
      content: "invalid",
      content_status: "invalid",
      content_sort: "invalid",
      q: "INDEX_ONLY_QUERY",
      group_type: "private_group",
      status: "active",
      sort: "name",
      page: 2
    }
    invalid_document = Nokogiri::HTML(response.body)
    expect(invalid_document.css("#admin_group_content_timeline tbody[data-thread-id]").size).to eq(4)
    expect(invalid_document.css("#admin_group_content_timeline tbody tr").size).to eq(7)
    expect(invalid_document.at_css("#admin_group_activity_controls nav a[aria-current='page']").text.strip).to eq("전체")
    expect(invalid_document.at_css("input[name='content_q']")["value"]).to be_blank

    inventory = { q: "Filtered content group", group_type: "public_group", status: "active", sort: "name", page: 2, per_page: 100 }
    get content_admin_group_path(active_group), params: {
      content: "comments",
      content_q: "FILTER",
      content_status: "active",
      content_sort: "oldest",
      inventory:,
      per_page: 50,
      all_page: 2
    }
    filtered_document = Nokogiri::HTML(response.body)
    expect(filtered_document.at_css("input[name='content']")["value"]).to eq("comments")
    expect(filtered_document.at_css("nav[aria-label='유형'] a[aria-current='page']").text.strip).to eq("댓글")
    reset_link = filtered_document.css("a").find { |link| link.text.strip == "조건 초기화" }
    expect(reset_link["href"]).to eq(
      content_admin_group_path(active_group, inventory:, content: "comments", per_page: 50)
    )
    book_link = filtered_document.css("nav a").find { |link| link.text.strip == "동아리짹" }
    expect(book_link["href"]).to include(
      "content=group",
      "content_q=FILTER",
      "content_status=active",
      "content_sort=oldest"
    )
    expect(book_link["href"]).not_to include("all_page")

    back_link = filtered_document.at_css(%(main a[data-back-link="true"]))
    expect(back_link["href"]).to eq(
      admin_groups_path(inventory)
    )
    expect(back_link["href"]).not_to include("content=", "content_", "all_page")

    details_link = filtered_document.css("#admin_group_identity a").find { |link| link.text.strip == "상세" }
    expect(details_link["href"]).to eq(
      admin_group_path(
        active_group,
        inventory:,
        per_page: 50,
        all_page: 2,
        content: "comments",
        content_q: "FILTER",
        content_status: "active",
        content_sort: "oldest"
      )
    )

    get reset_link["href"]
    reset_document = Nokogiri::HTML(response.body)
    expect(reset_document.at_css("input[name='content_q']")["value"]).to be_blank
    status_select = reset_document.at_css("select[name='content_status']")
    expect((status_select.at_css("option[selected]") || status_select.at_css("option"))["value"]).to eq("")
    sort_select = reset_document.at_css("select[name='content_sort']")
    expect((sort_select.at_css("option[selected]") || sort_select.at_css("option"))["value"]).to eq("recent")
    expect(reset_document.at_css("select[name='per_page'] option[selected]")["value"]).to eq("50")
  end

  it "paginates complete Group threads by latest activity at the database boundary" do
    active_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Paged content group", group_type: :public_group)
    base_time = Time.current
    source = group_admin.jjaeks.create!(
      group: active_group,
      content: "PAGED_GROUP_THREAD_SOURCE",
      created_at: base_time - 10.minutes
    )
    older_comment = source.comments.create!(
      user: group_admin,
      content: "PAGED_GROUP_SOURCE_COMMENT_1",
      created_at: base_time - 5.minutes
    )
    newer_comment = source.comments.create!(
      user: group_admin,
      content: "PAGED_GROUP_SOURCE_COMMENT_2",
      created_at: base_time
    )
    other_roots = 50.times.map do |index|
      group_admin.jjaeks.create!(
        group: active_group,
        content: "PAGED_GROUP_THREAD_#{index + 1}",
        created_at: base_time - (index + 1).hours
      )
    end
    sign_in admin

    get content_admin_group_path(active_group), params: {
      content: "all",
      content_q: "PAGED_GROUP",
      content_status: "active",
      content_sort: "recent"
    }

    first_page = Nokogiri::HTML(response.body)
    first_page_threads = first_page.css("#admin_group_content_timeline tbody[data-thread-id]")
    expect(first_page_threads.size).to eq(30)
    expect(first_page_threads.first["data-thread-id"].to_i).to eq(source.id)
    expect(first_page.at_css("tbody[data-thread-id='#{source.id}']").css("tr").map { |row| row["id"] }).to eq(
      [
        "group_timeline_jjaek_#{source.id}",
        "group_timeline_comment_#{older_comment.id}",
        "group_timeline_comment_#{newer_comment.id}"
      ]
    )
    expect(first_page.css("#admin_group_content_timeline tbody tr").size).to eq(32)
    expect(response.body).to include(
      "content=all",
      "content_q=PAGED_GROUP",
      "content_status=active",
      "content_sort=recent",
      "all_page=2"
    )

    get content_admin_group_path(active_group), params: {
      content: "all",
      content_q: "PAGED_GROUP",
      content_status: "active",
      content_sort: "recent",
      all_page: 2
    }
    second_page = Nokogiri::HTML(response.body)
    expect(second_page.css("#admin_group_content_timeline tbody[data-thread-id]").size).to eq(21)
    expect(second_page.css("#admin_group_content_timeline tbody tr").size).to eq(21)
    expect(second_page.at_css("tbody[data-thread-id]")["data-thread-id"].to_i).to eq(other_roots[29].id)
    expect(second_page.css("tbody[data-thread-id]").last["data-thread-id"].to_i).to eq(other_roots.last.id)

    get content_admin_group_path(active_group), params: { content_q: "PAGED_GROUP", content_sort: "oldest" }
    oldest_document = Nokogiri::HTML(response.body)
    expect(oldest_document.css("#admin_group_content_timeline tbody[data-thread-id]").first["data-thread-id"].to_i).to eq(
      other_roots.last.id
    )
  end

  it "preserves every close event across repeated operations cycles" do
    sign_in admin
    post admin_group_approvals_path(group)

    sign_in group_admin
    post group_closures_path(group), params: { group: { closure_reason: "First season ended" } }
    post group_reactivation_requests_path(group)

    sign_in admin
    post admin_group_approvals_path(group)

    sign_in group_admin
    post group_closures_path(group), params: { group: { closure_reason: "Second season ended" } }
    post group_reactivation_requests_path(group)

    sign_in admin
    post admin_group_approvals_path(group)

    expect(group.lifecycle_events.operations_closed.order(:created_at, :id).pluck(:detail)).to eq([ "First season ended", "Second season ended" ])
    expect(group.lifecycle_events.reactivation_requested.count).to eq(2)
    expect(group.lifecycle_events.reactivation_approved.count).to eq(2)

    get admin_group_path(group)
    entries = Nokogiri::HTML(response.body).css("#group_operation_history [data-history-entry]")
    opening_entry = entries.find { |entry| entry["data-history-entry"] == "opening_requested" }
    close_entries = entries.select { |entry| entry["data-history-entry"] == "operations_closed" }
    reactivation_entries = entries.select { |entry| entry["data-history-entry"] == "reactivation_requested" }

    expect(opening_entry).to be_present
    expect(reactivation_entries.size).to eq(2)
    expect(close_entries.map { |entry| entry.at_css("[data-history-detail='closure_reason'] p.whitespace-pre-wrap").text.strip }).to eq(
      [ "Second season ended", "First season ended" ]
    )

    expected_order = [ reactivation_entries.first, close_entries.first, reactivation_entries.second, close_entries.second, opening_entry ]
    expect(entries.select { |entry| expected_order.include?(entry) }).to eq(expected_order)
    expect(response.body).to include("운영 종료 사유", "First season ended", "Second season ended")
  end

  it "does not approve a group that is not pending" do
    group.active!
    sign_in admin

    get new_admin_group_approval_path(group)
    expect(response).to redirect_to(root_path)
    post admin_group_approvals_path(group)

    expect(response).to redirect_to(root_path)
    expect(group.reload).to be_active
  end

  it "rolls back approval when lifecycle event creation fails" do
    sign_in admin
    allow(GroupLifecycleEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupLifecycleEvent.new))
    event_count = GroupLifecycleEvent.count

    post admin_group_approvals_path(group)

    expect(response).to have_http_status(:unprocessable_content)
    expect(group.reload).to be_pending_approval
    expect(GroupLifecycleEvent.count).to eq(event_count)
  end
end
