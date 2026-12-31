require "rails_helper"

RSpec.describe "Group Jjaek moderation", type: :request do
  let!(:group_admin) { User.create!(name: "Group admin", email: "group-jjaek-moderator@example.com", password: "password123!") }
  let!(:author) { User.create!(name: "Author", email: "group-jjaek-moderation-author@example.com", password: "password123!") }
  let(:global_author) { User.create!(name: "Global author", email: "group-jjaek-moderation-global@example.com", password: "password123!", global_admin: true) }
  let!(:book) { Book.create!(title: "Moderated book", authors_text: "Author") }
  let!(:group) { Group.create!(lifecycle_status: :active, group_admin:, name: "Moderated group", group_type: :private_group) }

  before do
    group.group_memberships.create!(user: author, status: :active)
    sign_in group_admin
  end

  it "hides group jjaeks and group book jjaeks with group-admin attribution" do
    jjaeks = [
      author.jjaeks.create!(group:, content: "Group Jjaek"),
      create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, group:, content: "Group Book Jjaek")
    ]

    jjaeks.each do |jjaek|
      get jjaek_path(jjaek)
      detail = Nokogiri::HTML(response.body)
      action = detail.at_css("[data-jjaek-moderation-action]")
      expect(action["href"]).to eq(new_jjaek_group_hide_path(jjaek))
      expect(action.text.strip).to eq("숨김")
      expect(detail.at_css("[data-jjaek-moderation-history]")).to be_nil
      expect(detail.text).not_to include("콘텐츠 관리", "현재 상태")

      post jjaek_group_hides_path(jjaek), params: {
        moderation_action: { public_reason: "other", internal_note: "Not accepted" }
      }

      expect(jjaek.reload).to be_hidden
      expect(jjaek.current_hide_action).to have_attributes(
        actor: group_admin,
        public_reason: "other",
        moderation_authority: "group",
        internal_note: "Not accepted"
      )

      get jjaek_path(jjaek)
      expected_title = "동아리 관리자에 의해 숨겨진 짹입니다."
      expect(response.body).to include(expected_title, "기타", "Not accepted", %(href="#{new_jjaek_group_restoration_path(jjaek)}"), %(id="group_moderation_history"))
      detail = Nokogiri::HTML(response.body)
      hidden_article = detail.at_css("#jjaek_#{jjaek.id}")
      action = hidden_article.at_css("[data-jjaek-moderation-action]")
      expect(action["href"]).to eq(new_jjaek_group_restoration_path(jjaek))
      expect(action.text.strip).to eq("숨김 해제")
      expect(hidden_article.at_css("#comment_action_jjaek_#{jjaek.id}")).to be_present
      expect(hidden_article.text).to include("좋아요 0개", "댓글 0개")
      expect(hidden_article.text).not_to include("댓글 보기", "글 보기", "콘텐츠 관리", "현재 상태")
      expect(hidden_article.at_css("[data-jjaek-moderation-history]")).to be_present
      expect(hidden_article.at_css("#group_moderation_history")).to be_present
      expect(response.body.index(%(data-jjaek-moderation-action))).to be < response.body.index(%(id="group_moderation_history"))
      expect(detail.css('#group_moderation_history [data-role="internal-note"]').map(&:text).join).to include("Not accepted")
      expect(detail.text.scan("Not accepted").size).to eq(1)
    end
  end

  it "shows the complete group-origin moderation lifecycle newest first after restore" do
    global_admin = User.create!(name: "Platform admin", email: "group-history-platform@example.com", password: "password123!", global_admin: true)
    target = author.jjaeks.create!(group:, content: "History target")

    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other", internal_note: "FIRST GROUP NOTE").call!
    Jjaeks::Restore.new(target, expected_action_id: target.current_hide_action&.id, actor: group_admin, public_reason: "First restore", internal_note: "").call!
    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "spam_advertising", internal_note: "SECOND GROUP NOTE").call!
    Jjaeks::Restore.new(target, expected_action_id: target.current_hide_action&.id, actor: group_admin, public_reason: "Second restore", internal_note: "RESTORE GROUP NOTE").call!
    Jjaeks::Hide.new(target, actor: global_admin, public_reason: "service_disruption", internal_note: "PLATFORM HIDE NOTE").call!
    Jjaeks::Restore.new(target, expected_action_id: target.current_hide_action&.id, actor: global_admin, public_reason: "Platform restore", internal_note: "PLATFORM RESTORE NOTE").call!

    get jjaek_path(target)

    expect(response).to have_http_status(:ok)
    history = Nokogiri::HTML(response.body).at_css("#group_moderation_history")
    expect(history).to be_present
    entries = history.css("li")
    expect(entries.size).to eq(4)
    entry_texts = entries.map(&:text).map(&:squish)
    group_actions = target.moderation_actions.where(moderation_authority: "group").order(created_at: :desc, id: :desc)
    expect(entry_texts[0]).to include("복구 동아리 관리자 Group admin · #{I18n.l(group_actions[0].created_at, format: :short)}", "사유 Second restore", "메모 RESTORE GROUP NOTE")
    expect(entry_texts[1]).to include("숨김 동아리 관리자 Group admin · #{I18n.l(group_actions[1].created_at, format: :short)}", "사유 스팸·광고", "메모 SECOND GROUP NOTE")
    expect(entry_texts[2]).to include("복구 동아리 관리자 Group admin · #{I18n.l(group_actions[2].created_at, format: :short)}", "사유 First restore")
    expect(entry_texts[3]).to include("숨김 동아리 관리자 Group admin · #{I18n.l(group_actions[3].created_at, format: :short)}", "사유 기타", "메모 FIRST GROUP NOTE")
    expect(entries[3].at_css('[data-role="internal-note"]')).to be_present
    expect(entries[2].at_css('[data-role="internal-note"]')).to be_nil
    expect(history.text).not_to include("조치 주체:", "실제 처리자:", "처리 시각:")
    expect(history.text).not_to include("PLATFORM HIDE NOTE")
    expect(history.text).not_to include("PLATFORM RESTORE NOTE")
    expect(history.text).not_to include("Platform restore")
    expect(history.text).not_to include("서비스 운영 방해")
    expect(target.reload).not_to be_hidden
  end

  it "shows group-origin hidden reading context to members without exposing the body or mutations" do
    member = User.create!(name: "Member", email: "hidden-group-card-member@example.com", password: "password123!")
    global_admin = User.create!(name: "Platform admin", email: "hidden-group-card-platform@example.com", password: "password123!", global_admin: true)
    group.group_memberships.create!(user: member, status: :active)
    target = author.jjaeks.create!(group:, content: "Hidden group card target")
    target.likes.create!(user: author)
    target.comments.create!(user: author, content: "Existing hidden comment")
    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other", internal_note: "PRIVATE GROUP NOTE").call!
    comments_panel_id = "comments_panel_group_jjaek_#{target.id}"

    [ group_admin, global_admin ].each do |moderator|
      sign_in moderator
      get group_path(group)
      moderator_card = Nokogiri::HTML(response.body).at_css("#jjaek_#{target.id}")
      expect(moderator_card.text).to include("좋아요 1개", "댓글 1개", "글 보기")
      expect(moderator_card.at_css("#comment_action_jjaek_#{target.id}")).to be_present
      expect(moderator_card.at_css(%(a[href="#{jjaek_comments_path(target, comments_context: :group)}"]))).to be_present
      expect(moderator_card.at_css(%(a[href="#{jjaek_path(target, return_to: group_path(group))}"]))).to be_present
      expect(moderator_card.at_css("##{comments_panel_id}")).to be_present
      expect(moderator_card.at_css(%(form[action="#{jjaek_like_path(target)}"]))).to be_nil
      expect(moderator_card.text).not_to include("다시짹")

      get jjaek_comments_path(target, comments_context: :group),
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response.body).to include(%(target="#{comments_panel_id}"), "Existing hidden comment")
      expect(response.body).not_to include(%(action="#{jjaek_comments_path(target)}"))
    end

    sign_in member
    get group_path(group)
    member_card = Nokogiri::HTML(response.body).at_css("#jjaek_#{target.id}")
    expect(member_card).to be_present
    expect(member_card.text).to include("동아리 관리자에 의해 숨겨진 짹입니다.", "기타", "좋아요 1개", "댓글 1개", "글 보기")
    expect(member_card.text).not_to include("Hidden group card target", "PRIVATE GROUP NOTE")
    expect(member_card.at_css(%(a[href="#{jjaek_comments_path(target, comments_context: :group)}"]))).to be_present
    expect(member_card.at_css(%(a[href="#{jjaek_path(target, return_to: group_path(group))}"]))).to be_present
    expect(member_card.at_css("##{comments_panel_id}")).to be_present
    expect(member_card.at_css(%(form[action="#{jjaek_like_path(target)}"]))).to be_nil
    expect(member_card.text).not_to include("다시짹")

    get jjaek_comments_path(target, comments_context: :group),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="#{comments_panel_id}"), "Existing hidden comment")
    expect(response.body).not_to include(%(action="#{jjaek_comments_path(target)}"))

    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    detail = Nokogiri::HTML(response.body)
    expect(detail.text).to include("동아리 관리자에 의해 숨겨진 짹입니다.", "기타", "Existing hidden comment")
    expect(detail.text).not_to include("Hidden group card target", "PRIVATE GROUP NOTE", "운영 이력")
    expect(detail.at_css(%(form[action="#{jjaek_comments_path(target)}"]))).to be_nil
    expect(detail.at_css(%(form[action="#{jjaek_like_path(target)}"]))).to be_nil
  end

  it "withholds a hidden group requote and its comments while the surviving source is unreadable" do
    member = User.create!(name: "Member", email: "hidden-group-requote-member@example.com", password: "password123!")
    group.group_memberships.create!(user: member, status: :active)
    source = group_admin.jjaeks.create!(content: "Original post", visibility: :public_jjaek)
    requote = author.jjaeks.create!(group:, quoted_jjaek: source, content: "Group opinion")
    comment = requote.comments.create!(user: author, content: "Existing group discussion")
    Jjaeks::Hide.new(requote, actor: group_admin, public_reason: "other").call!
    source.update!(visibility: :private_jjaek)
    sign_in member

    get group_path(group)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("#jjaek_#{requote.id}")).to be_nil

    get jjaek_path(requote)
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(comment.content)

    get jjaek_comments_path(requote, comments_context: :group), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(comment.content)

    source.destroy_or_tombstone!

    get jjaek_path(requote)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content)

    get jjaek_comments_path(requote, comments_context: :group), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content)
  end

  it "shows a hidden deleted group tombstone only while Group read access remains valid" do
    member = User.create!(name: "Member", email: "hidden-deleted-group-member@example.com", password: "password123!")
    membership = group.group_memberships.create!(user: member, status: :active)
    target = author.jjaeks.create!(group:, content: "HIDDEN DELETED GROUP BODY")
    target.comments.create!(user: member, content: "HIDDEN DELETED GROUP COMMENT")
    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other").call!

    sign_in author
    delete jjaek_path(target)
    expect(target.reload).to be_deleted
    expect(target).to be_hidden

    sign_in member
    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("jjaeks.labels.deleted"), "HIDDEN DELETED GROUP COMMENT")
    expect(response.body).not_to include("HIDDEN DELETED GROUP BODY")
    tombstone = Nokogiri::HTML(response.body).at_css("#jjaek_#{target.id}")
    expect(tombstone.to_html).not_to include(author.name, user_path(author), author.email)
    expect(tombstone.css("img")).to be_empty
    expect(tombstone.at_css(%(time[datetime="#{target.deleted_at.iso8601}"]))).to be_present

    sign_in group_admin
    get jjaek_path(target)
    detail = Nokogiri::HTML(response.body)
    jjaek_article = detail.at_css("#jjaek_#{target.id}")
    expect(jjaek_article.at_css(%(img[alt="#{author.name}"]))).to be_present
    expect(jjaek_article.at_css(%(a[href="#{user_path(author)}"]))).to be_present
    expect(jjaek_article.at_css("[data-jjaek-moderation-action]")).to be_nil
    expect(jjaek_article.at_css("[data-jjaek-moderation-history]")).to be_present
    expect(jjaek_article.at_css("#group_moderation_history")).to be_present
    expect(response.body).not_to include(%(href="#{new_jjaek_group_restoration_path(target)}"))
    expect(response.body).not_to include(%(href="#{new_jjaek_group_hide_path(target)}"))
    expect(response.body.index(%(id="group_moderation_history"))).to be < response.body.index(%(id="comments_panel_jjaek_#{target.id}"))

    sign_in member
    membership.destroy!
    get jjaek_path(target)
    expect(response).to have_http_status(:not_found)
  end

  it "keeps group and platform authority boundaries for hidden Jjaeks" do
    outsider = User.create!(name: "Outsider", email: "hidden-group-outsider@example.com", password: "password123!")
    global_admin = User.create!(name: "Platform admin", email: "hidden-group-platform@example.com", password: "password123!", global_admin: true)
    group_hidden = author.jjaeks.create!(group:, content: "GROUP HIDDEN BODY")
    platform_hidden = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, group:, content: "PLATFORM HIDDEN BODY")
    Jjaeks::Hide.new(group_hidden, actor: group_admin, public_reason: "other").call!
    Jjaeks::Hide.new(platform_hidden, actor: global_admin, public_reason: "other").call!

    sign_in outsider
    get group_path(group)
    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
    get jjaek_path(group_hidden)
    expect(response).to have_http_status(:not_found)

    member = User.create!(name: "Member", email: "hidden-platform-member@example.com", password: "password123!")
    group.group_memberships.create!(user: member, status: :active)
    sign_in member
    get group_path(group)
    expect(response.body).to include(%(id="jjaek_#{group_hidden.id}"))
    expect(response.body).to include(%(id="jjaek_#{platform_hidden.id}"))
    expect(response.body).to include("시스템 관리자에 의해 숨겨진 짹입니다.")
    expect(response.body).not_to include("PLATFORM HIDDEN BODY")

    get jjaek_path(platform_hidden)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("시스템 관리자에 의해 숨겨진 짹입니다.")
    expect(response.body).not_to include("PLATFORM HIDDEN BODY")
    card = Nokogiri::HTML(response.body).at_css("#jjaek_#{platform_hidden.id}")
    expect(card.to_html).not_to include(book.title, %(href="#{user_path(author)}"), %(alt="#{author.name}"))
  end

  it "shows platform-hidden book originals to the current manager without exposing platform audit details" do
    platform_admin = User.create!(name: "Platform admin", email: "hidden-book-platform@example.com", password: "password123!", global_admin: true)
    target = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, group:, content: "PLATFORM HIDDEN BOOK BODY")
    reply = target.comments.create!(user: group_admin, content: "Existing public reply")
    target.likes.create!(user: group_admin)
    group_hide = Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other", internal_note: "Previous group note").call!.current_hide_action
    Jjaeks::Restore.new(target, actor: group_admin, expected_action_id: group_hide.id, public_reason: "Resolved").call!
    Jjaeks::Hide.new(target, actor: platform_admin, public_reason: "other", internal_note: "Platform private note").call!

    [ group_path(group), groups_path, user_path(author), book_path(book, group_id: group.id), jjaek_path(target) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      card = Nokogiri::HTML(response.body).at_css("#jjaek_#{target.id}")
      expect(card.text).to include(I18n.t("jjaeks.moderation.hidden_by_system_admin"), I18n.t("jjaeks.moderation.reasons.other"),
        I18n.t("jjaeks.meta.likes", count: 1), I18n.t("jjaeks.meta.comments", count: 1))
      expect(card.text).to include(target.content, author.name)
      expect(card.at_css("img[alt='#{author.name}']")).to be_present
      expect(card.at_css("a[href='#{user_path(author)}']")).to be_present
      expect(card.text).to include(book.title) unless path == book_path(book, group_id: group.id)
      expect(card.text).not_to include("Platform private note")
      expect(card.at_css("a[href^='#{new_jjaek_group_restoration_path(target)}']")).to be_nil
    end

    expect(response.body).to include(reply.content, "Previous group note")
    expect(response.body).not_to include("Platform private note")

    cursor = FeedPage.verifier.generate([ 1.minute.from_now.iso8601, 1, target.id ])
    get group_path(group), params: { cursor: }, headers: { "Accept" => "text/vnd.turbo-stream.html", "X-Feed-Pagination" => "true" }
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(id="jjaek_#{target.id}"), I18n.t("jjaeks.moderation.hidden_by_system_admin"), target.content, book.title)
    expect(response.body).not_to include("Platform private note")

    get search_path, params: { q: target.content, type: "jjaeks" }
    expect(Nokogiri::HTML(response.body).at_css("a[href^='#{jjaek_path(target)}']")).to be_nil

    sign_in author
    get jjaek_path(target)
    expect(response.body).to include(target.content, book.title)
    expect(response.body).not_to include("Previous group note", "Platform private note")

    sign_in platform_admin
    get jjaek_path(target)
    expect(response.body).to include(target.content, book.title, "Previous group note", "Platform private note")

    original_content = target.content
    target.destroy_or_tombstone!
    sign_in group_admin
    get jjaek_path(target)
    page = Nokogiri::HTML(response.body)
    card = page.at_css("#jjaek_#{target.id}")
    expect(card.text).to include(I18n.t("jjaeks.labels.deleted"))
    expect(card.to_html).not_to include(original_content, "Platform private note")
    expect(page.text).to include(reply.content, "Previous group note")
  end

  it "lets the manager read a hidden requote and its hidden source through authorized previews" do
    platform_admin = User.create!(name: "Platform admin", email: "hidden-requote-platform@example.com", password: "password123!", global_admin: true)
    source = group_admin.jjaeks.create!(group:, content: "PRIVATE SOURCE EXCERPT")
    hidden_quote = author.jjaeks.create!(group:, quoted_jjaek: source, content: "HIDDEN QUOTE OPINION")
    surviving_quote = group_admin.jjaeks.create!(group:, quoted_jjaek: source, content: "VISIBLE QUOTE OPINION")
    Jjaeks::Hide.new(hidden_quote, actor: platform_admin, public_reason: "other").call!

    get jjaek_path(hidden_quote)
    card = Nokogiri::HTML(response.body).at_css("#jjaek_#{hidden_quote.id}")
    expect(card.text).to include(I18n.t("jjaeks.moderation.hidden_by_system_admin"))
    expect(card.text).to include(hidden_quote.content, source.content)
    expect(card.at_css("img")).to be_present

    Jjaeks::Hide.new(source, actor: platform_admin, public_reason: "other").call!
    get content_group_path(group), params: { content: "requote" }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#group_content_jjaek_#{surviving_quote.id}").text).to include(surviving_quote.content)
    expect(page.at_css("#group_content_jjaek_#{surviving_quote.id} [data-field='source-summary']").text).to include(source.content)
    expect(page.at_css("#group_content_jjaek_#{surviving_quote.id} [data-field='source-hidden-notice']").text)
      .to include(I18n.t("jjaeks.moderation.hidden_by_system_admin"))
    expect(response.body).to include(hidden_quote.content)

    get jjaek_path(hidden_quote)
    expect(response.body).to include(hidden_quote.content, source.content)
    expect(JjaekPolicy.new(group_admin, surviving_quote)).not_to be_visible_for_interaction

    sign_in author
    get jjaek_path(hidden_quote)
    expect(response.body).to include(hidden_quote.content)
    expect(response.body).not_to include(source.content)
  end

  it "blocks both new hides and restorations in an inactive group" do
    inactive_group = Group.create!(
      lifecycle_status: :active,
      group_admin:,
      name: "Inactive group",
      group_type: :private_group
    )
    hidden_before_closure = author.jjaeks.create!(group: inactive_group, content: "Hidden before closure")
    new_target = author.jjaeks.create!(group: inactive_group, content: "New inactive target")
    Jjaeks::Hide.new(hidden_before_closure, actor: group_admin, public_reason: "other").call!
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)

    expect {
      post jjaek_group_hides_path(new_target), params: { moderation_action: { public_reason: "other" } }
    }.not_to change(ModerationAction, :count)
    expect(new_target.reload).not_to be_hidden

    expect {
      post jjaek_group_restorations_path(hidden_before_closure), params: { expected_action_id: hidden_before_closure.current_hide_action&.id, moderation_action: { public_reason: "Resolved" } }
    }.not_to change(ModerationAction, :count)
    expect(hidden_before_closure.reload).to be_hidden
  end

  it "rejects ineligible hide targets" do
    other_group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Other group", group_type: :public_group)
    pending_group = Group.create!(group_admin:, name: "Pending group", group_type: :private_group, application_purpose: "Pending")
    suspended_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended group", group_type: :private_group, operation_suspended_at: Time.current)
    targets = [
      group_admin.jjaeks.create!(group:, content: "Own target"),
      global_author.jjaeks.create!(group:, content: "Global target"),
      author.jjaeks.create!(content: "Personal target"),
      author.jjaeks.create!(group: other_group, content: "Other group target"),
      author.jjaeks.create!(group: pending_group, content: "Pending target"),
      author.jjaeks.create!(group: suspended_group, content: "Suspended target")
    ]

    targets.each do |target|
      expect {
        post jjaek_group_hides_path(target), params: { moderation_action: { public_reason: "other" } }
      }.not_to change(ModerationAction, :count)
      expect(target.reload).not_to be_hidden
    end
  end

  it "restores a hide from the same group authority after an admin transfer" do
    current_admin = User.create!(name: "New admin", email: "new-group-jjaek-moderator@example.com", password: "password123!")
    group.group_memberships.create!(user: current_admin, status: :active)
    target = author.jjaeks.create!(group:, content: "Transferred moderation")
    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other", internal_note: "Previous admin note").call!
    hide = target.current_hide_action
    platform_admin = User.create!(name: "Platform admin", email: "transfer-platform@example.com", password: "password123!", global_admin: true)
    platform_target = author.jjaeks.create!(group:, content: "Platform hidden after transfer")
    Jjaeks::Hide.new(platform_target, actor: platform_admin, public_reason: "other", internal_note: "Platform transfer note").call!
    group.transfer_admin_to!(current_admin, by: group_admin)

    sign_in group_admin
    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("동아리 관리자에 의해 숨겨진 짹입니다.")
    expect(response.body).not_to include("Transferred moderation")
    expect(response.body).not_to include("Previous admin note")
    expect(response.body).not_to include(%(id="group_moderation_history"))
    expect(response.body).not_to include(%(href="#{new_jjaek_group_restoration_path(target)}"))
    get jjaek_path(platform_target)
    expect(response.body).to include(I18n.t("jjaeks.moderation.hidden_by_system_admin"))
    expect(response.body).not_to include(platform_target.content, "Platform transfer note")

    sign_in current_admin

    get jjaek_path(platform_target)
    expect(response.body).to include(platform_target.content)
    expect(response.body).not_to include("Platform transfer note", new_jjaek_group_restoration_path(platform_target))

    get jjaek_path(target)
    expect(response.body).to include("동아리 관리자에 의해 숨겨진 짹입니다.", target.content, "Previous admin note", %(href="#{new_jjaek_group_restoration_path(target)}"))
    expect(hide.reload).to be_group_authority

    post jjaek_group_restorations_path(target), params: {
      expected_action_id: target.current_hide_action&.id,
      moderation_action: { public_reason: "Resolved", internal_note: "Not accepted" }
    }

    expect(target.reload).not_to be_hidden
    expect(target.moderation_actions.action_type_restore.sole).to have_attributes(
      actor: current_admin,
      public_reason: "Resolved",
      moderation_authority: "group",
      internal_note: "Not accepted",
      reversal_of: hide
    )

    get jjaek_path(target)
    history = Nokogiri::HTML(response.body).at_css("#group_moderation_history")
    expect(history.text).to include("Group admin", "Previous admin note", "New admin", "Resolved", "Not accepted")
  end

  it "limits group-origin internal notes to the current group admin and global admins" do
    member = User.create!(name: "Member", email: "group-note-member@example.com", password: "password123!")
    other_group_admin = User.create!(name: "Other admin", email: "other-group-note-admin@example.com", password: "password123!")
    global_admin = User.create!(name: "Global admin", email: "global-group-note-admin@example.com", password: "password123!", global_admin: true)
    group.group_memberships.create!(user: member, status: :active)
    other_group = Group.create!(lifecycle_status: :active, group_admin: other_group_admin, name: "Other note group", group_type: :private_group)
    other_group.group_memberships.create!(user: author, status: :active)
    target = author.jjaeks.create!(group:, content: "Group note target")
    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other", internal_note: "GROUP ORIGIN NOTE").call!

    sign_in author
    get jjaek_path(target)
    expect(response.body).not_to include("운영 이력")
    expect(response.body).not_to include("GROUP ORIGIN NOTE")

    sign_in member
    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("GROUP ORIGIN NOTE")
    expect(response.body).not_to include(%(id="group_moderation_history"))

    sign_in other_group_admin
    get jjaek_path(target)
    expect(response).to have_http_status(:not_found)

    sign_in global_admin
    get jjaek_path(target)
    expect(response.body).to include("GROUP ORIGIN NOTE")
    expect(response.body).not_to include(%(id="group_moderation_history"))

    sign_in group_admin
    post jjaek_group_restorations_path(target), params: { expected_action_id: target.current_hide_action&.id, moderation_action: { public_reason: "Visible again" } }

    sign_in author
    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(%(id="group_moderation_history"))

    sign_in member
    get jjaek_path(target)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(%(id="group_moderation_history"))
  end

  it "rejects restore outside the current group authority boundary" do
    global_admin = User.create!(name: "Platform admin", email: "platform-group-jjaek-moderator@example.com", password: "password123!", global_admin: true)
    global_hide = author.jjaeks.create!(group:, content: "Global hide")
    Jjaeks::Hide.new(global_hide, actor: global_admin, public_reason: "other").call!
    global_admin.update_column(:global_admin, false)

    get jjaek_path(global_hide)
    expect(response.body).to include("시스템 관리자에 의해 숨겨진 짹입니다.")
    expect(response.body).not_to include(%(href="#{new_jjaek_group_restoration_path(global_hide)}"))
    expect(global_hide.current_hide_action).to be_platform_authority

    other_group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Other restore group", group_type: :public_group)
    pending_group = Group.create!(group_admin:, name: "Pending restore group", group_type: :private_group, application_purpose: "Pending")
    suspended_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended restore group", group_type: :private_group, operation_suspended_at: Time.current)
    own_target = group_admin.jjaeks.create!(group:, content: "Own hidden target")
    other_target = author.jjaeks.create!(group: other_group, content: "Other hidden target")
    pending_target = author.jjaeks.create!(group: pending_group, content: "Pending hidden target")
    suspended_target = author.jjaeks.create!(group: suspended_group, content: "Suspended hidden target")

    [ own_target, other_target, pending_target, suspended_target ].each do |target|
      target.update!(hidden_at: Time.current)
      ModerationAction.create!(target:, actor: author, action_type: :hide, public_reason: "other", moderation_authority: "group")
    end

    [ global_hide, own_target, other_target, pending_target, suspended_target ].each do |target|
      expect {
        post jjaek_group_restorations_path(target), params: { expected_action_id: target.current_hide_action&.id, moderation_action: { public_reason: "Blocked" } }
      }.not_to change(ModerationAction, :count)
      expect(target.reload).to be_hidden
    end
  end

  it "requires a public reason for group hide and restore" do
    target = author.jjaeks.create!(group:, content: "Reason target")

    expect {
      post jjaek_group_hides_path(target), params: { moderation_action: { public_reason: "" } }
    }.not_to change(ModerationAction, :count)
    expect(target.reload).not_to be_hidden

    Jjaeks::Hide.new(target, actor: group_admin, public_reason: "other").call!
    expect {
      post jjaek_group_restorations_path(target), params: { expected_action_id: target.current_hide_action&.id, moderation_action: { public_reason: "" } }
    }.not_to change(ModerationAction, :count)
    expect(target.reload).to be_hidden
  end
end
