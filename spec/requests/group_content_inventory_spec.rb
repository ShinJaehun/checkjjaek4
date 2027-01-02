require "rails_helper"

RSpec.describe "Group content inventory", type: :request do
  let(:group_admin) { User.create!(name: "Group admin", email: "content-inventory-admin@example.com", password: "password123!") }
  let(:group) { Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Reading club", group_type: :private_group) }

  def expect_path_and_query(url, path:, query:)
    parsed = URI.parse(url)
    expect(parsed.path).to eq(path)
    expect(Rack::Utils.parse_query(parsed.query)).to eq(query.stringify_keys)
  end

  def inventory_moderation_form_action(path:, filters:)
    page = Nokogiri::HTML(response.body)
    cancel = page.css("a").find { |link| link.text.strip == I18n.t("content_inventory.actions.back_to_management") }
    expect(cancel).to be_present
    expect_path_and_query(cancel["href"], path: content_group_path(group), query: filters)

    form = page.at_css(%(form[action^="#{path}"]))
    expect(form).to be_present
    action = form["action"]
    expect_path_and_query(action, path:, query: filters.merge(return_to: "group_content"))
    action
  end

  it "requires authentication" do
    get content_group_path(group)

    expect(response).to redirect_to(new_user_session_path)
  end

  it "binds and masks the content search for both management views" do
    platform_admin = User.create!(name: "Platform admin", email: "content-search-platform@example.com",
                                  password: "password123!", global_admin: true)
    term = "GROUP_CONTENT_LOG_SECRET %_'"
    root_match = group_admin.jjaeks.create!(group:, content: "Prefix #{term} suffix")
    comment_match = group_admin.jjaeks.create!(group:, content: "A root matched by its comment")
    comment_match.comments.create!(user: group_admin, content: "Prefix #{term} suffix")
    group_admin.jjaeks.create!(group:, content: "GROUP_CONTENT_LOG_SECRET AZ'")
    other_group = Group.create!(group_admin:, name: "Other club", lifecycle_status: :active)
    group_admin.jjaeks.create!(group: other_group, content: term)

    { group_admin => content_group_path(group), platform_admin => content_admin_group_path(group) }.each do |actor, path|
      sign_in actor
      output = StringIO.new
      allow(ActiveRecord::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(output))

      get path, params: { content_q: term.downcase }

      expect(response).to have_http_status(:ok)
      thread_ids = Nokogiri::HTML(response.body).css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }
      expect(thread_ids).to contain_exactly(root_match.id, comment_match.id)
      expect(request.filtered_parameters.fetch("content_q")).to eq("[FILTERED]")
      expect(Rack::Utils.parse_query(request.filtered_path.split("?", 2).last).fetch("content_q")).to eq("[FILTERED]")
      search_lines = output.string.lines.grep(/ILIKE/)
      expect(search_lines.any? { |line| line.include?("MATERIALIZED") }).to be(true)
      expect(search_lines).to all(include('["content_q", "[FILTERED]"]'))
      expect(output.string.downcase).not_to include("group_content_log_secret")
    end
  end

  it "renders the inventory entry page for the current admin of an active group" do
    sign_in group_admin

    get content_group_path(group)

    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    expect(document.at_css("#group_content_inventory h2").text).to eq(I18n.t("groups.content_inventory.title"))
    expect(document.at_css("#group_content_inventory nav[aria-label='유형']")).to be_present
    expect(document.text).not_to include("이 동아리의 짹과 댓글을 글별로 함께 확인합니다.")
  end

  it "lets the current admin inspect an inactive group" do
    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    sign_in group_admin

    get content_group_path(group)

    expect(response).to have_http_status(:ok)
  end

  it "lets the current admin inspect an operation-suspended group" do
    group.update!(operation_suspended_at: Time.current)
    sign_in group_admin

    get content_group_path(group)

    expect(response).to have_http_status(:ok)
  end

  it "rejects the admin of a pending group" do
    pending = Group.create!(group_admin: group_admin, name: "Pending club", group_type: :private_group, application_purpose: "Read together")
    sign_in group_admin

    get content_group_path(pending)

    expect(response).to redirect_to(root_path)
  end

  it "rejects an ordinary member" do
    member = User.create!(name: "Member", email: "content-inventory-member@example.com", password: "password123!")
    group.group_memberships.create!(user: member, status: :active)
    sign_in member

    get content_group_path(group)

    expect(response).to redirect_to(root_path)
  end

  it "rejects the admin of another group" do
    other_admin = User.create!(name: "Other admin", email: "content-inventory-other-admin@example.com", password: "password123!")
    Group.create!(lifecycle_status: :active, group_admin: other_admin, name: "Other club", group_type: :public_group)
    sign_in other_admin

    get content_group_path(group)

    expect(response).to redirect_to(root_path)
  end

  it "rejects a global admin who does not administer the group" do
    global_admin = User.create!(name: "Global admin", email: "content-inventory-global-only@example.com", password: "password123!", global_admin: true)
    sign_in global_admin

    get content_group_path(group)

    expect(response).to redirect_to(root_path)
  end

  it "denies the member inventory to a system admin with legacy ownership" do
    global_admin = User.create!(name: "Global owner", email: "content-inventory-global-owner@example.com", password: "password123!", global_admin: true)
    owned_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Owned club", group_type: :private_group)
    owned_group.update_column(:group_admin_id, global_admin.id)
    sign_in global_admin

    get content_group_path(owned_group)

    expect(response).to redirect_to(root_path)
  end

  it "moves inventory access to the new admin after transfer" do
    new_admin = User.create!(name: "New admin", email: "content-inventory-new-admin@example.com", password: "password123!")
    group.group_memberships.create!(user: new_admin, status: :active)
    sign_in group_admin

    get content_group_path(group)
    expect(response).to have_http_status(:ok)

    post group_admin_transfer_requests_path(group), params: { target_id: new_admin.id, expected_admin_id: group_admin.id,
      expected_admin_transfer_version: group.admin_transfer_version }
    expect(group.reload.group_admin).to eq(group_admin)
    transfer = group.admin_transfer_requests.pending.sole
    sign_in new_admin
    patch accept_group_admin_transfer_request_path(transfer)
    expect(group.reload.group_admin).to eq(new_admin)

    sign_in group_admin
    get content_group_path(group)
    expect(response).to redirect_to(root_path)

    sign_in new_admin
    get content_group_path(group)
    expect(response).to have_http_status(:ok)
  end

  it "shows complete threads and hidden originals while redacting deleted bodies and platform audit details" do
    author = User.create!(name: "Thread author", email: "group-content-thread-author@example.com", password: "password123!")
    hidden_author = User.create!(name: "Hidden writer", email: "group-content-hidden-author@example.com", password: "password123!")
    platform_admin = User.create!(name: "Platform admin", email: "group-content-thread-platform@example.com", password: "password123!", global_admin: true)
    base_time = 2.hours.ago
    root = author.jjaeks.create!(group:, content: "VISIBLE_ROOT_BODY", created_at: base_time)
    older_comment = root.comments.create!(user: author, content: "OLDER_COMMENT_BODY", created_at: base_time + 10.minutes)
    newer_comment = root.comments.create!(user: author, content: "NEWER_COMMENT_BODY", created_at: base_time + 20.minutes)
    group_hidden_comment = root.comments.create!(user: author, content: "GROUP_HIDDEN_COMMENT_BODY")
    platform_hidden_comment = root.comments.create!(user: hidden_author, content: "PLATFORM_HIDDEN_COMMENT_BODY")
    own_comment = root.comments.create!(user: group_admin, content: "OWN_COMMENT_BODY")
    global_admin_comment = root.comments.create!(user: platform_admin, content: "GLOBAL_ADMIN_COMMENT_BODY")
    Comments::Hide.new(group_hidden_comment, actor: group_admin, public_reason: "other").call!
    Comments::Hide.new(platform_hidden_comment, actor: platform_admin, public_reason: "other", internal_note: "Platform comment note").call!

    group_hidden_root = author.jjaeks.create!(group:, content: "GROUP_HIDDEN_ROOT_BODY")
    Jjaeks::Hide.new(group_hidden_root, actor: group_admin, public_reason: "other").call!
    platform_hidden_root = hidden_author.jjaeks.create!(group:, content: "PLATFORM_HIDDEN_ROOT_BODY")
    Jjaeks::Hide.new(platform_hidden_root, actor: platform_admin, public_reason: "other", internal_note: "Platform post note").call!
    deleted_root = author.jjaeks.create!(group:, content: "DELETED_ROOT_BODY")
    deleted_root.comments.create!(user: author, content: "COMMENT_ON_DELETED_ROOT")
    deleted_root.destroy_or_tombstone!
    deleted_root.update_columns(content: "DELETED_ROOT_BODY")
    own_root = group_admin.jjaeks.create!(group:, content: "OWN_ROOT_BODY")
    global_admin_root = platform_admin.jjaeks.create!(group:, content: "GLOBAL_ADMIN_ROOT_BODY")
    book = Book.create!(title: "INVENTORY_PRIVATE_BOOK")
    [ root, group_hidden_root, platform_hidden_root, deleted_root ].each do |post|
      post.jjaek_book_attachments.create!(book:, position: 0)
    end

    other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other club", group_type: :public_group)
    author.jjaeks.create!(group: other_group, content: "OTHER_GROUP_BODY")
    sign_in group_admin

    get content_group_path(group)

    expect(response).to have_http_status(:ok)
    document = Nokogiri::HTML(response.body)
    thread = document.at_css("tbody[data-thread-id='#{root.id}']")
    expect(document.at_css("#group_content_jjaek_#{root.id} [data-field='metadata']").text).to include("책 1권 첨부", group.name)
    expect(document.at_css("#group_content_jjaek_#{group_hidden_root.id} [data-field='metadata']").text).to include("책 1권 첨부")
    expect(document.at_css("#group_content_jjaek_#{platform_hidden_root.id} [data-field='metadata']").text).to include("책 1권 첨부")
    expect(document.at_css("#group_content_jjaek_#{deleted_root.id} [data-field='metadata']")).to be_nil
    expect(document.css("[data-field='reference']")).to be_empty
    expect(response.body).not_to include(book.title)
    row_ids = thread.css("tr").map { |row| row["id"] }
    expect(row_ids.first(3)).to eq([ "group_content_jjaek_#{root.id}", "group_content_comment_#{older_comment.id}", "group_content_comment_#{newer_comment.id}" ])
    expect(thread.at_css("#group_content_comment_#{older_comment.id} td:first-child [data-thread-connector]")).to be_present
    expect(document.at_css("#group_content_card_comment_#{older_comment.id}[data-thread-reply]")).to be_present
    expect(
      thread.at_css("#group_content_jjaek_#{root.id} [data-field='author'] img")["alt"]
    ).to eq(author.name)
    expect(document.css("thead th").last.text).to eq(I18n.t("content_inventory.fields.actions"))
    root_link = document.at_css("#group_content_jjaek_#{root.id} [data-field='actions'] a")
    comment_link = document.at_css("#group_content_comment_#{newer_comment.id} [data-field='actions'] a")
    expect(root_link.text).to include(I18n.t("content_inventory.actions.direct"))
    expect(root_link["href"]).to eq(jjaek_path(root, return_to: content_group_path(group)))
    expect(comment_link.text).to include(I18n.t("content_inventory.actions.direct"))
    expect(comment_link["href"]).to eq(jjaek_path(root, return_to: content_group_path(group), anchor: ActionView::RecordIdentifier.dom_id(newer_comment)))
    actions_for = lambda do |row_id|
      document.css("##{row_id} [data-field='actions'] a").map { |link| [ link.text.strip, link["href"] ] }
    end
    direct = I18n.t("content_inventory.actions.direct")
    history = I18n.t("admin.jjaeks.moderation.history")
    hide = I18n.t("jjaeks.moderation.group_admin.actions.hide")
    restore = I18n.t("jjaeks.moderation.group_admin.actions.restore")
    expect(actions_for.call("group_content_jjaek_#{root.id}")).to eq([
      [ direct, jjaek_path(root, return_to: content_group_path(group)) ], [ hide, new_jjaek_group_hide_path(root, return_to: "group_content") ]
    ])
    expect(actions_for.call("group_content_jjaek_#{group_hidden_root.id}")).to eq([
      [ direct, jjaek_path(group_hidden_root, return_to: content_group_path(group)) ],
      [ history, jjaek_path(group_hidden_root, return_to: content_group_path(group), anchor: "group_moderation_history") ],
      [ restore, new_jjaek_group_restoration_path(group_hidden_root, return_to: "group_content") ]
    ])
    expect(actions_for.call("group_content_jjaek_#{platform_hidden_root.id}")).to eq([
      [ direct, jjaek_path(platform_hidden_root, return_to: content_group_path(group)) ]
    ])
    expect(actions_for.call("group_content_jjaek_#{deleted_root.id}")).to eq([
      [ direct, jjaek_path(deleted_root, return_to: content_group_path(group)) ]
    ])
    comment_direct = jjaek_path(root, return_to: content_group_path(group), anchor: ActionView::RecordIdentifier.dom_id(newer_comment))
    expect(actions_for.call("group_content_comment_#{newer_comment.id}")).to eq([
      [ direct, comment_direct ],
      [ I18n.t("comments.moderation.group_admin.actions.hide"), new_jjaek_comment_group_hide_path(root, newer_comment, return_to: "group_content") ]
    ])
    expect(actions_for.call("group_content_comment_#{group_hidden_comment.id}")).to eq([
      [ direct, jjaek_path(root, return_to: content_group_path(group), anchor: ActionView::RecordIdentifier.dom_id(group_hidden_comment)) ],
      [ history, jjaek_path(root, return_to: content_group_path(group), anchor: "moderation_history_comment_#{group_hidden_comment.id}") ],
      [ I18n.t("comments.moderation.group_admin.actions.restore"), new_jjaek_comment_group_restoration_path(root, group_hidden_comment, return_to: "group_content") ]
    ])
    expect(actions_for.call("group_content_comment_#{platform_hidden_comment.id}").map(&:last)).to eq([
      jjaek_path(root, return_to: content_group_path(group), anchor: ActionView::RecordIdentifier.dom_id(platform_hidden_comment))
    ])
    [ own_root, global_admin_root ].each do |unmoderatable_root|
      expect(actions_for.call("group_content_jjaek_#{unmoderatable_root.id}").map(&:last)).to eq([ jjaek_path(unmoderatable_root, return_to: content_group_path(group)) ])
    end
    [ own_comment, global_admin_comment ].each do |unmoderatable_comment|
      expect(actions_for.call("group_content_comment_#{unmoderatable_comment.id}").map(&:last)).to eq([
        jjaek_path(root, return_to: content_group_path(group), anchor: ActionView::RecordIdentifier.dom_id(unmoderatable_comment))
      ])
    end
    expect(document.css("[data-field='actions'] a[href^='/admin/']")).to be_empty
    expect(response.body).to include("VISIBLE_ROOT_BODY", "OLDER_COMMENT_BODY", "GROUP_HIDDEN_ROOT_BODY", "GROUP_HIDDEN_COMMENT_BODY")
    expect(response.body).to include("COMMENT_ON_DELETED_ROOT")
    expect(response.body).to include(platform_hidden_root.content, platform_hidden_comment.content)
    expect(response.body).not_to include("DELETED_ROOT_BODY", "OTHER_GROUP_BODY", "Platform comment note", "Platform post note")
    [ "#group_content_jjaek_#{platform_hidden_root.id}", "#group_content_comment_#{platform_hidden_comment.id}",
      "#group_content_card_jjaek_#{platform_hidden_root.id}", "#group_content_card_comment_#{platform_hidden_comment.id}" ].each do |selector|
      item = document.at_css(selector)
      expect(item.at_css("[data-field='author'] img")["alt"]).to eq(hidden_author.name)
      expect(item.at_css("[data-field='hidden-notice']").text).to include(I18n.t("jjaeks.moderation.reasons.other"))
    end
    expect(document.at_css("#group_content_jjaek_#{platform_hidden_root.id} [data-field='hidden-notice']").text).to include(I18n.t("jjaeks.moderation.hidden_by_system_admin"))
    expect(document.at_css("#group_content_comment_#{platform_hidden_comment.id} [data-field='hidden-notice']").text).to include(I18n.t("comments.moderation.hidden_by_platform"))
    expect(document.at_css("#group_content_jjaek_#{deleted_root.id} [data-field='body']").text).to include(I18n.t("content_inventory.deleted"))
    active_status = document.at_css("#group_content_jjaek_#{root.id} [data-field='status'] span")
    hidden_status = document.at_css("#group_content_jjaek_#{group_hidden_root.id} [data-field='status'] span")
    deleted_status = document.at_css("#group_content_jjaek_#{deleted_root.id} [data-field='status'] span")
    expect(active_status.text.strip).to eq("정상")
    expect(active_status.text).not_to include("공개")
    expect(hidden_status.text.strip).to eq("숨김")
    expect(deleted_status.text.strip).to eq("삭제됨")
    expect(document.css("a[href^='/admin/']")).to be_empty
    root_card = document.at_css("#group_content_card_jjaek_#{root.id}")
    expect(root_card.at_css("header time + [data-field='status']").text.strip).to eq(active_status.text.strip)
    expect(root_card.at_css("[data-field='excerpt'].truncate")).to be_present
    expect(root_card.at_css("[data-field='metadata'].truncate")).to be_present
    expect(thread.at_css("[data-field='excerpt'].truncate, [data-field='metadata'].truncate")).to be_nil

    table_threads = document.css("tbody[data-thread-id]")
    mobile_threads = document.css("[data-mobile-thread-id]")
    expect(mobile_threads.map { |item| item["data-mobile-thread-id"] }).to eq(table_threads.map { |item| item["data-thread-id"] })
    mobile_threads.zip(table_threads).each do |mobile_thread, table_thread|
      cards = mobile_thread.css("ol > li[id]")
      rows = table_thread.css("tr")
      expect(cards.map { |card| card["id"].sub("group_content_card_", "group_content_") }).to eq(rows.map { |row| row["id"] })
      cards.zip(rows).each do |card, row|
        expect(card.at_css("[data-field='body']").text.squish).to eq(row.at_css("[data-field='body']").text.squish)
        expect(card.at_css("[data-field='status']").text.strip).to eq(row.at_css("[data-field='status']").text.strip)
        expect(actions_for.call(card["id"])).to eq(actions_for.call(row["id"]))
      end
    end

    { "group" => platform_hidden_root, "comments" => platform_hidden_comment }.each do |section, hidden_record|
      [ hidden_record.content, hidden_author.name ].each do |term|
        get content_group_path(group), params: { content: section, content_status: "hidden", content_q: term }
        results = Nokogiri::HTML(response.body)
        expect(results.css("#group_content_timeline tbody tr").map { |row| row.at_css("[data-field='excerpt']").text }).to eq([ hidden_record.content ])
        expect(results.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.#{section}", count: 1))
      end
    end
  end

  it "keeps the administrator's own platform-hidden originals readable without granting moderation actions" do
    platform_admin = User.create!(name: "Platform admin", email: "own-hidden-inventory@example.com", password: "password123!", global_admin: true)
    root = group_admin.jjaeks.create!(group:, content: "MY HIDDEN INVENTORY POST")
    comment = root.comments.create!(user: group_admin, content: "MY HIDDEN INVENTORY REPLY")
    Jjaeks::Hide.new(root, actor: platform_admin, public_reason: "other", internal_note: "Private platform note").call!
    Comments::Hide.new(comment, actor: platform_admin, public_reason: "other").call!
    sign_in group_admin

    [ root, comment ].each do |target|
      get content_group_path(group), params: { content_status: "hidden", content_q: target.content }
      page = Nokogiri::HTML(response.body)
      thread = page.at_css("tbody[data-thread-id='#{root.id}']")
      expect(thread.text).to include(root.content, comment.content)
      expect(thread.css("[data-action-slot='history'] a, [data-action-slot='moderation'] a")).to be_empty
      expect(response.body).not_to include("Private platform note")
    end
  end

  it "returns to the filtered inventory after hiding and restoring a Jjaek" do
    author = User.create!(name: "Return author", email: "group-content-return-author@example.com", password: "password123!")
    root = author.jjaeks.create!(group:, content: "RETURN_ROOT_BODY")
    sign_in group_admin
    filters = { content: "group", content_q: "RETURN_ROOT_BODY", content_status: "active", content_sort: "oldest", all_page: "1" }

    get content_group_path(group, filters.merge(redirect_url: "https://example.invalid/elsewhere"))
    hide_link = Nokogiri::HTML(response.body).at_css("#group_content_jjaek_#{root.id} a[href*='group_hides/new']")
    expect(hide_link).to be_present
    expect_path_and_query(hide_link["href"], path: new_jjaek_group_hide_path(root), query: filters.merge(return_to: "group_content"))

    get hide_link["href"]
    hide_action = inventory_moderation_form_action(path: jjaek_group_hides_path(root), filters:)
    post hide_action, params: { moderation_action: { public_reason: "" } }
    expect(response).to have_http_status(:unprocessable_content)
    inventory_moderation_form_action(path: jjaek_group_hides_path(root), filters:)
    expect(root.reload).not_to be_hidden

    post hide_action, params: { moderation_action: { public_reason: "other" } }
    expect(root.reload).to be_hidden
    expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.hidden"))
    expect_path_and_query(response.location, path: content_group_path(group), query: filters)

    filters[:content_status] = "hidden"
    get content_group_path(group, filters)
    restore_link = Nokogiri::HTML(response.body).at_css("#group_content_jjaek_#{root.id} a[href*='group_restorations/new']")
    expect(restore_link).to be_present
    expect_path_and_query(restore_link["href"], path: new_jjaek_group_restoration_path(root), query: filters.merge(return_to: "group_content"))

    get restore_link["href"]
    restore_action = inventory_moderation_form_action(path: jjaek_group_restorations_path(root), filters:)
    post restore_action, params: { expected_action_id: root.current_hide_action.id, moderation_action: { public_reason: "Reviewed" } }
    expect(root.reload).not_to be_hidden
    expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.restored"))
    expect_path_and_query(response.location, path: content_group_path(group), query: filters)

    get new_jjaek_group_hide_path(root)
    detail_page = Nokogiri::HTML(response.body)
    cancel = detail_page.css("a").find { |link| link.text.strip == I18n.t("jjaeks.moderation.group_admin.cancel") }
    expect(cancel["href"]).to eq(jjaek_path(root))
    expect(detail_page.at_css(%(form[action^="#{jjaek_group_hides_path(root)}"]))["action"]).to eq(jjaek_group_hides_path(root))
    post jjaek_group_hides_path(root), params: { moderation_action: { public_reason: "other" } }
    expect(response).to redirect_to(jjaek_path(root))
  end

  it "returns to the filtered inventory after hiding and restoring a Comment" do
    author = User.create!(name: "Comment return author", email: "group-content-comment-return@example.com", password: "password123!")
    root = author.jjaeks.create!(group:, content: "COMMENT_RETURN_PARENT")
    comment = root.comments.create!(user: author, content: "RETURN_COMMENT_BODY")
    sign_in group_admin
    filters = { content: "comments", content_q: "RETURN_COMMENT_BODY", content_status: "active", content_sort: "oldest", all_page: "1" }

    get content_group_path(group, filters)
    hide_link = Nokogiri::HTML(response.body).at_css("#group_content_comment_#{comment.id} a[href*='group_hides/new']")
    expect(hide_link).to be_present
    expect_path_and_query(hide_link["href"], path: new_jjaek_comment_group_hide_path(root, comment), query: filters.merge(return_to: "group_content"))

    get hide_link["href"]
    hide_action = inventory_moderation_form_action(path: jjaek_comment_group_hides_path(root, comment), filters:)
    post hide_action, params: { moderation_action: { public_reason: "other" } }
    expect(comment.reload).to be_hidden
    expect_path_and_query(response.location, path: content_group_path(group), query: filters)

    filters[:content_status] = "hidden"
    get content_group_path(group, filters)
    restore_link = Nokogiri::HTML(response.body).at_css("#group_content_comment_#{comment.id} a[href*='group_restorations/new']")
    expect(restore_link).to be_present
    expect_path_and_query(restore_link["href"], path: new_jjaek_comment_group_restoration_path(root, comment), query: filters.merge(return_to: "group_content"))

    get restore_link["href"]
    restore_action = inventory_moderation_form_action(path: jjaek_comment_group_restorations_path(root, comment), filters:)
    post restore_action, params: { expected_action_id: comment.current_hide_action.id, moderation_action: { public_reason: "Reviewed" } }
    expect(comment.reload).not_to be_hidden
    expect_path_and_query(response.location, path: content_group_path(group), query: filters)
  end

  it "applies search, type, status, and activity ordering without searching author emails" do
    author = User.create!(name: "Unique Writer", email: "inventory-search-email@example.com", password: "password123!")
    book = Book.create!(title: "Filter book", authors_text: "Author")
    base_time = 3.hours.ago
    general = author.jjaeks.create!(group:, content: "SORT_SCOPE_GENERAL", created_at: base_time)
    comment = general.comments.create!(user: author, content: "GENERAL_COMMENT", created_at: base_time + 2.hours)
    book_root = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, group:, content: "SORT_SCOPE_BOOK", created_at: base_time + 1.hour)
    hidden = author.jjaeks.create!(group:, content: "HIDDEN_FILTER_BODY")
    Jjaeks::Hide.new(hidden, actor: group_admin, public_reason: "other").call!
    deleted = author.jjaeks.create!(group:, content: "DELETED_FILTER_BODY")
    deleted.comments.create!(user: author, content: "Preserved comment")
    deleted.destroy_or_tombstone!
    sign_in group_admin

    get content_group_path(group), params: {
      content: "group", content_q: "SORT_SCOPE", content_status: "active", content_sort: "oldest"
    }
    book_document = Nokogiri::HTML(response.body)
    expect(book_document.css("tbody tr").map { |row| row["id"] }).to eq([ "group_content_jjaek_#{general.id}", "group_content_jjaek_#{book_root.id}" ])
    expect(book_document.at_css("[data-field='content-count']").text).to eq("동아리짹 2건")
    expect(book_document.at_css("select[name='content_sort'] option[selected]").text).to eq("오래된 작성순")
    expect(book_document.at_css("nav[aria-label='#{I18n.t("content_inventory.fields.kind")}'] a[aria-current='page']").text).to include(I18n.t("groups.content_inventory.navigation.group"))
    search_label = I18n.t("content_inventory.filters.search")
    expect(book_document.at_css("input[name='content_q'][aria-label='#{search_label}'][placeholder='#{search_label}']")).to be_present
    expect(book_document.at_css("input[name='content_q']")["value"]).to eq("SORT_SCOPE")
    expect(book_document.at_css("select[name='content_status'] option[selected]")["value"]).to eq("active")
    expect(book_document.at_css("select[name='content_sort'] option[selected]")["value"]).to eq("oldest")
    expect(response.body).to include("책 1권 첨부", I18n.t("admin.user_content.kinds.group_general"))
    expect(response.body).not_to include(book.title)
    expect(book_document.css("[data-field='reference']")).to be_empty

    get content_group_path(group), params: { content: "comments", content_q: "GENERAL_COMMENT" }
    comments = Nokogiri::HTML(response.body)
    expect(comments.css("tbody tr").map { |row| row["id"] }).to eq([ "group_content_comment_#{comment.id}" ])
    expect(comments.at_css("[data-field='content-count']").text).to eq("댓글 1건")
    expect(comments.css("[data-thread-connector], [data-thread-reply]")).to be_empty
    expect(response.body).not_to include("SORT_SCOPE_GENERAL")

    get content_group_path(group), params: { content_status: "hidden" }
    expect(Nokogiri::HTML(response.body).css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq([ hidden.id ])

    get content_group_path(group), params: { content_status: "deleted" }
    expect(Nokogiri::HTML(response.body).css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq([ deleted.id ])

    get content_group_path(group), params: { content_q: author.email }
    expect(Nokogiri::HTML(response.body).css("tbody[data-thread-id]")).to be_empty
    expect(response.body).to include(I18n.t("content_inventory.no_matches"))

    get content_group_path(group), params: { content_q: "Unique Writer", content: "group" }
    expect(Nokogiri::HTML(response.body).css("tbody tr").map { |row| row["id"] })
      .to match_array([ general, book_root, hidden, deleted ].map { |post| "group_content_jjaek_#{post.id}" })

    get content_group_path(group), params: { content_q: "SORT_SCOPE", content_sort: "recent" }
    expect(Nokogiri::HTML(response.body).css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq([ general.id, book_root.id ])

    get content_group_path(group), params: { content_q: "SORT_SCOPE", content_sort: "oldest" }
    expect(Nokogiri::HTML(response.body).css("tbody[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }).to eq([ book_root.id, general.id ])
  end

  it "classifies club requotes and searches their own content in the requote view" do
    source_author = User.create!(name: "Readable original author", email: "group-content-source@example.com", password: "password123!")
    source = source_author.jjaeks.create!(content: "READABLE_ORIGINAL #{"x" * 145} TRUNCATED_SUFFIX")
    post = group_admin.jjaeks.create!(group:, content: "THREAD_MATCH ordinary post")
    requote = group_admin.jjaeks.create!(group:, quoted_jjaek: source, content: "Club requote")
    comment = requote.comments.create!(user: group_admin, content: "THREAD_MATCH comment")
    other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other club")
    group_admin.jjaeks.create!(quoted_jjaek: source, content: "THREAD_MATCH personal requote")
    group_admin.jjaeks.create!(group: other_group, quoted_jjaek: source, content: "THREAD_MATCH other club requote")
    sign_in group_admin

    get content_group_path(group)
    page = Nokogiri::HTML(response.body)
    expect(page.css("nav[aria-label='유형'] a").map { |link| link.text.strip }).to eq([ "전체", "동아리짹", "다시짹", "댓글" ])
    ordinary_badge = page.at_css("#group_content_jjaek_#{post.id} [data-activity-kind='group_general']")
    expect(ordinary_badge.text.strip).to eq("동아리짹")
    row = page.at_css("#group_content_jjaek_#{requote.id}")
    expect(row.css("[data-activity-kind]").map { |badge| badge.text.strip }).to eq([ "다시짹" ])
    expect(row.at_css("[data-activity-kind='requote']")["class"]).to include("bg-violet-100")
    summary = row.at_css("[data-field='source-summary']").text
    card = page.at_css("#group_content_card_jjaek_#{requote.id}")
    expect(card.at_css("[data-field='source-summary'].truncate").text).to eq(summary)
    expect(summary).to include(source_author.name, "READABLE_ORIGINAL")
    expect(summary).not_to include("TRUNCATED_SUFFIX")
    expect(page.at_css("#group_content_comment_#{comment.id} [data-activity-kind='comments']").text.strip).to eq("댓글")

    filters = { content: "requote", content_q: "THREAD_MATCH", content_status: "active", content_sort: "oldest" }
    get content_group_path(group), params: filters
    expect(Nokogiri::HTML(response.body).css("tbody tr")).to be_empty
    filters[:content_q] = "Club requote"
    get content_group_path(group), params: filters
    page = Nokogiri::HTML(response.body)
    expect(page.css("tbody tr").map { |row| row["id"] }).to eq([ "group_content_jjaek_#{requote.id}" ])
    selected_type = page.at_css("nav[aria-label='유형'] a[aria-current='page']")
    expect_path_and_query(selected_type["href"], path: content_group_path(group), query: filters)

    get content_group_path(group), params: { content: "group" }
    expect(Nokogiri::HTML(response.body).css("tbody tr").map { |row| row["id"] }).to eq([ "group_content_jjaek_#{post.id}" ])
  end

  it "withholds unreadable, hidden and deleted sources from the club inventory" do
    platform_admin = User.create!(name: "Operator", email: "group-source-operator@example.com", password: "password123!", global_admin: true)
    source_author = User.create!(name: "Restricted original author", email: "restricted-group-source@example.com", password: "password123!")
    private_post = source_author.jjaeks.create!(content: "PRIVATE_ORIGINAL")
    hidden_post = source_author.jjaeks.create!(content: "HIDDEN_ORIGINAL")
    deleted_post = source_author.jjaeks.create!(content: "DELETED_ORIGINAL")
    previous_source = source_author.jjaeks.create!(content: "PREVIOUS_PUBLIC_ORIGINAL")
    requotes = [ private_post, hidden_post, deleted_post, previous_source ].map do |source|
      group_admin.jjaeks.create!(group:, quoted_jjaek: source, content: "Retained club requote")
    end
    other_group = Group.create!(lifecycle_status: :active, group_admin: source_author, name: "Private other club", group_type: :private_group)
    cross_group_post = source_author.jjaeks.create!(group: other_group, content: "PRIVATE_CLUB_ORIGINAL")
    private_post.update!(visibility: :private_jjaek)
    Jjaeks::Hide.new(hidden_post, actor: platform_admin, public_reason: "other").call!
    deleted_post.destroy_or_tombstone!
    # Keep a historical cross-club reference without granting permission to create one.
    requotes.last.update_columns(quoted_jjaek_id: cross_group_post.id)
    sign_in group_admin

    get content_group_path(group), params: { content: "requote" }

    page = Nokogiri::HTML(response.body)
    expect(page.css("tbody tr").map { |row| row["id"] }).to match_array(requotes.map { |post| "group_content_jjaek_#{post.id}" })
    expect(page.at_css("#group_content_jjaek_#{requotes[2].id} [data-activity-kind='requote']").text.strip).to eq("다시짹")
    expect(page.css("[data-field='source-summary']")).to be_empty
    expect(response.body).not_to include("PRIVATE_ORIGINAL", "HIDDEN_ORIGINAL", "DELETED_ORIGINAL", "PRIVATE_CLUB_ORIGINAL", source_author.name)
  end

  it "preserves filters in pagination links and resets the page when the type changes" do
    author = User.create!(name: "Page author", email: "group-content-page-author@example.com", password: "password123!")
    51.times do |index|
      author.jjaeks.create!(group:, content: "PAGE_FILTER_CONTENT_#{index}")
    end
    sign_in group_admin

    get content_group_path(group), params: {
      content: "all", content_q: "PAGE_FILTER", content_status: "active", content_sort: "oldest"
    }

    document = Nokogiri::HTML(response.body)
    expect(document.css("tbody[data-thread-id]").size).to eq(50)
    next_link = document.at_css("#group_content_timeline nav a[href*='all_page=2']")
    expect(next_link).to be_present
    expect(next_link["href"]).to include("content=all", "content_q=PAGE_FILTER", "content_status=active", "content_sort=oldest")

    get content_group_path(group), params: {
      content: "all", content_q: "PAGE_FILTER", content_status: "active", content_sort: "oldest", all_page: 2
    }
    page_two = Nokogiri::HTML(response.body)
    expect(page_two.css("tbody[data-thread-id]").size).to eq(1)
    type_link = page_two.at_css("a[href*='content=requote']")
    expect(type_link["href"]).to include("content_q=PAGE_FILTER", "content_status=active", "content_sort=oldest")
    expect(type_link["href"]).not_to include("all_page")
  end
end
