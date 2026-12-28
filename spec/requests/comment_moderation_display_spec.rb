require "rails_helper"

RSpec.describe "Comment moderation display", type: :request do
  let!(:author) { User.create!(name: "Comment author", email: "display-comment-author@example.com", password: "password123!") }
  let!(:viewer) { User.create!(name: "Viewer", email: "display-comment-viewer@example.com", password: "password123!") }
  let!(:admin) { User.create!(name: "Admin", email: "display-comment-admin@example.com", password: "password123!", global_admin: true) }
  let!(:group_admin) { User.create!(name: "Group admin", email: "display-comment-group-admin@example.com", password: "password123!") }
  let!(:jjaek) { author.jjaeks.create!(content: "Public parent") }
  let!(:comment) { jjaek.comments.create!(user: author, content: "HIDDEN COMMENT SECRET") }

  it "shows only a placeholder and public reason to ordinary readers in HTML and Turbo" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other", internal_note: "PRIVATE NOTE").call!
    sign_in viewer

    get jjaek_path(jjaek)
    comment_article = Nokogiri::HTML(response.body).at_css("#comment_#{comment.id}")
    expect(response.body).to include("시스템 관리자에 의해 숨겨진 댓글입니다.", "숨김 사유", "기타", "댓글 1개")
    expect(response.body).not_to include("HIDDEN COMMENT SECRET", "PRIVATE NOTE", new_admin_jjaek_comment_restoration_path(jjaek, comment))
    expect(comment_article.to_html).not_to include(author.name, user_path(author), author.email)
    expect(comment_article.css("img")).to be_empty
    expect(comment_article["class"].split).to include("bg-red-50/60", "text-red-900", "inset-ring-1", "inset-ring-red-200")
    expect(comment_article.at_css("p.font-semibold").text).to eq(I18n.t("comments.moderation.hidden_by_platform"))
    expect(comment_article.element_children.size).to eq(1)
    expect(comment_article.at_css("[data-comment-moderation-action]")).to be_nil
    expect(comment_article.text).not_to include("콘텐츠 관리", "현재 상태")

    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response.body).to include("시스템 관리자에 의해 숨겨진 댓글입니다.", "기타")
    expect(response.body).not_to include("HIDDEN COMMENT SECRET", "PRIVATE NOTE")
    comment_article = Nokogiri::HTML.fragment(response.body).at_css("#comment_#{comment.id}")
    expect(comment_article.to_html).not_to include(author.name, user_path(author), author.email)
    expect(comment_article.css("img")).to be_empty
  end

  it "omits the hidden comment author from a personal book's inline panel" do
    book = Book.create!(title: "Inline comment book", authors_text: "Book author")
    book_jjaek = create_jjaek_with_books(books: [ book ], user: viewer, content: "Book parent")
    book_comment = book_jjaek.comments.create!(user: author, content: "Hidden book comment")
    Comments::Hide.new(book_comment, actor: admin, public_reason: "other").call!
    sign_in viewer

    get jjaek_comments_path(book_jjaek, comments_context: :book, book_id: book.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    article = Nokogiri::HTML.fragment(response.body).at_css("#comment_#{book_comment.id}")
    expect(article.text).to include(I18n.t("comments.moderation.hidden_by_platform"))
    expect(article.to_html).not_to include(author.name, user_path(author), book_comment.content)
    expect(article.css("img")).to be_empty
  end

  { platform: :admin, group: :group_admin }.each do |authority, actor_name|
    it "limits author details for #{authority}-hidden group comments and restores them for members" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Author visibility group", group_type: :approval_group)
      [ author, viewer ].each { |member| group.group_memberships.create!(user: member, status: :active) }
      books = authority == :group ? [ Book.create!(title: "Group comment book", authors_text: "Book author") ] : []
      parent = create_jjaek_with_books(books:, user: group_admin, group:, content: "Group parent")
      group_comment = parent.comments.create!(user: author, content: "Group comment source")
      actor = public_send(actor_name)
      Comments::Hide.new(group_comment, actor:, public_reason: "spam_advertising", internal_note: "Private moderation note").call!

      comment_selector = "#comment_#{group_comment.id}"
      avatar_selector = %(img[alt="#{author.name}"])
      notice = I18n.t("comments.moderation.hidden_by_#{authority}")
      [ admin, group_admin, author ].each do |reader|
        sign_in reader
        get jjaek_path(parent)
        article = Nokogiri::HTML(response.body).at_css(comment_selector)
        expect(article.text).to include(author.name, group_comment.content, notice)
        expect(article.at_css(avatar_selector)).to be_present
      end

      sign_in viewer
      get jjaek_path(parent)
      article = Nokogiri::HTML(response.body).at_css(comment_selector)
      expect(response.body).to include("댓글 1개")
      expect(article.text).to include(notice, I18n.t("jjaeks.moderation.reasons.spam_advertising"))
      expect(article.to_html).not_to include(author.name, user_path(author), author.email, group_comment.content, "Private moderation note")
      expect(article.css("img")).to be_empty
      expect(article["class"].split).to include("bg-red-50/60")

      comments_path = jjaek_comments_path(parent, comments_context: :group)
      headers = { "Accept" => "text/vnd.turbo-stream.html" }
      get comments_path, headers:
      article = Nokogiri::HTML.fragment(response.body).at_css(comment_selector)
      expect(article.text).to include(notice)
      expect(article.to_html).not_to include(author.name, user_path(author), group_comment.content)
      expect(article.css("img")).to be_empty

      Comments::Restore.new(group_comment, actor:, expected_action_id: group_comment.current_hide_action.id,
                            public_reason: "Review complete").call!
      expect(group_comment.reload).not_to be_hidden

      get(comments_path, headers:)
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")

      article = Nokogiri::HTML.fragment(response.body).at_css(comment_selector)
      expect(article).to be_present
      expect(article.text).to include(author.name, group_comment.content)
      expect(article.at_css(avatar_selector)).to be_present
      expect(article.text).not_to include(notice, "Review complete", "Private moderation note")
      expect(article["class"].split).to include("bg-stone-50")
      expect(article["class"].split).not_to include("bg-red-50/60", "inset-ring-red-200")
    end
  end

  [
    [ JjaeksController, :jjaek_path, :viewer, "text/html" ],
    [ CommentsController, :jjaek_comments_path, :admin, "text/vnd.turbo-stream.html" ]
  ].each do |controller, path_helper, reader, media_type|
    it "renders a safe placeholder when restoration follows the comment read in #{media_type}" do
      hide_note = "PRIVATE HIDE NOTE"
      restore_note = "PRIVATE RESTORE NOTE"
      Comments::Hide.new(comment, actor: admin, public_reason: "other", internal_note: hide_note).call!
      hide_action = comment.current_hide_action
      sign_in public_send(reader)

      allow_any_instance_of(controller).to receive(:prepare_comment_moderation).and_wrap_original do |prepare, comments|
        snapshot = comments.to_a.find { |record| record.id == comment.id }
        if snapshot&.hidden?
          Comments::Restore.new(Comment.find(comment.id), actor: admin, expected_action_id: hide_action.id,
            public_reason: "Resolved", internal_note: restore_note).call!
        end
        prepare.call(comments)
      end

      path = public_send(path_helper, jjaek)
      headers = { "Accept" => media_type }
      get(path, headers:)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq(media_type)
      article = Nokogiri::HTML.fragment(response.body).at_css("#comment_#{comment.id}")
      expect(article.css("p").map { |paragraph| paragraph.text.strip }).to include(I18n.t("comments.moderation.statuses.hidden"))
      if reader == :viewer
        expect(article.to_html).not_to include(author.name, user_path(author))
        expect(article.css("img")).to be_empty
      end
      expect(article.text).not_to include(I18n.t("comments.moderation.reason"))
      expect(article.at_css("[data-comment-moderation-action]")).to be_nil
      expect(response.body).not_to include(comment.content, hide_note, restore_note)
      expect(comment.reload).not_to be_hidden

      get(path, headers:)

      expect(response).to have_http_status(:ok)
      article = Nokogiri::HTML.fragment(response.body).at_css("#comment_#{comment.id}")
      expect(article.at_css("[data-comment-edit-target='display']").text).to eq(comment.content)
      expect(article.at_css(%(img[alt="#{author.name}"]))).to be_present
      expect(article["class"].split).to include("bg-stone-50")
      expect(article["class"].split).not_to include("bg-red-50/60", "text-red-900", "inset-ring-1", "inset-ring-red-200")
      expect(article.css("p").map { |paragraph| paragraph.text.strip }).not_to include(I18n.t("comments.moderation.statuses.hidden"))
      if reader == :admin
        expect(article.at_css("#moderation_history_comment_#{comment.id}").text).to include(hide_note, restore_note)
      else
        expect(response.body).not_to include(hide_note, restore_note)
      end
    end
  end

  it "shows the hidden source and delete to its author without moderation controls" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other", internal_note: "PRIVATE NOTE").call!
    sign_in author

    get jjaek_path(jjaek)
    comment_article = Nokogiri::HTML(response.body).at_css("#comment_#{comment.id}")

    expect(response.body).to include("HIDDEN COMMENT SECRET", "시스템 관리자에 의해 숨겨진 댓글입니다.", "기타")
    expect(response.body).to include(jjaek_comment_path(jjaek, comment))
    expect(response.body).not_to include("PRIVATE NOTE", new_admin_jjaek_comment_restoration_path(jjaek, comment))
    expect(response.body).not_to include(new_jjaek_comment_group_restoration_path(jjaek, comment))
    expect(comment_article.at_css("[data-comment-moderation-action]")).to be_nil
    expect(comment_article.text).not_to include("콘텐츠 관리", "현재 상태")
    notice, original_card = comment_article.element_children
    expect(notice.at_css(%(form[action="#{jjaek_comment_path(jjaek, comment)}"]))).to be_present
    expect(original_card.at_css(%(img[alt="#{author.name}"]))).to be_present
    expect(original_card.text).to include(comment.content)
  end

  it "shows Group hide and restore Action links only to the current Group admin" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Display group", group_type: :private_group)
    group.group_memberships.create!(user: author, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group parent")
    group_comment = group_jjaek.comments.create!(user: author, content: "GROUP COMMENT SECRET")
    sign_in group_admin

    get jjaek_path(group_jjaek)
    comment_article = Nokogiri::HTML(response.body).at_css("#comment_#{group_comment.id}")
    action = comment_article.at_css("[data-comment-moderation-action]")
    expect(action["href"]).to eq(new_jjaek_comment_group_hide_path(group_jjaek, group_comment))
    expect(action.text.strip).to eq("숨김")
    header = comment_article.element_children.first
    expect(header.at_css(%(img[alt="#{author.name}"]))).to be_present
    expect(header.at_css("[data-comment-moderation-action]")).to eq(action)
    expect(comment_article.text).not_to include("콘텐츠 관리", "현재 상태")
    expect(response.body).not_to include(%(name="moderation_action[public_reason]"), %(name="moderation_action[internal_note]"))
    expect(response.body).not_to include(new_admin_jjaek_comment_hide_path(group_jjaek, group_comment))

    Comments::Hide.new(group_comment, actor: admin, public_reason: "other", internal_note: "PLATFORM NOTE").call!
    get jjaek_path(group_jjaek)
    comment_article = Nokogiri::HTML(response.body).at_css("#comment_#{group_comment.id}")
    expect(response.body).to include("GROUP COMMENT SECRET", "시스템 관리자에 의해 숨겨진 댓글입니다.", "기타")
    expect(response.body).not_to include("PLATFORM NOTE", new_jjaek_comment_group_restoration_path(group_jjaek, group_comment))
    expect(comment_article.at_css("[data-comment-moderation-action]")).to be_nil

    Comments::Restore.new(group_comment, expected_action_id: group_comment.current_hide_action&.id, actor: admin, public_reason: "Resolved").call!
    Comments::Hide.new(group_comment, actor: group_admin, public_reason: "other").call!
    get jjaek_path(group_jjaek)
    comment_article = Nokogiri::HTML(response.body).at_css("#comment_#{group_comment.id}")
    action = comment_article.at_css("[data-comment-moderation-action]")
    expect(response.body).to include("GROUP COMMENT SECRET", "동아리 관리자에 의해 숨겨진 댓글입니다.")
    expect(comment_article["class"].split).to include("bg-red-50/60", "text-red-900", "inset-ring-1", "inset-ring-red-200")
    expect(comment_article.at_css("p.font-semibold").text).to eq(I18n.t("comments.moderation.hidden_by_group"))
    expect(action["href"]).to eq(new_jjaek_comment_group_restoration_path(group_jjaek, group_comment))
    expect(action.text.strip).to eq("숨김 해제")
    expect(response.body).not_to include(new_admin_jjaek_comment_restoration_path(group_jjaek, group_comment))

    notice, original_card, history_area = comment_article.element_children
    expect(notice.element_children.first.text).to include(I18n.t("comments.moderation.hidden_by_group"), "기타")
    expect(notice.at_css("[data-comment-moderation-action]")).to eq(action)
    expect(original_card["class"].split).to include("bg-white", "rounded-xl", "border-red-100")
    expect(original_card.at_css(%(img[alt="#{author.name}"]))).to be_present
    expect(original_card.text).to include(author.name, group_comment.content)
    expect(history_area.at_css("#moderation_history_comment_#{group_comment.id}")).to be_present
  end

  it "shows platform controls for another user's comment but author-first for an admin's own comment" do
    own_comment = jjaek.comments.create!(user: admin, content: "ADMIN OWN SECRET")
    sign_in admin

    get jjaek_path(jjaek)
    document = Nokogiri::HTML(response.body)
    action = document.at_css("#comment_#{comment.id} [data-comment-moderation-action]")
    expect(action["href"]).to eq(new_admin_jjaek_comment_hide_path(jjaek, comment))
    expect(action.text.strip).to eq("숨김")
    expect(document.at_css("#comment_#{own_comment.id} [data-comment-moderation-action]")).to be_nil
    expect(response.body).not_to include(new_admin_jjaek_comment_hide_path(jjaek, own_comment))

    Comments::Hide.new(comment, actor: admin, public_reason: "other").call!

    own_comment.update!(hidden_at: Time.current)
    ModerationAction.create!(target: own_comment, actor: group_admin, action_type: :hide, public_reason: "other",
                             internal_note: "OWN COMMENT INTERNAL NOTE", moderation_authority: "platform")

    get jjaek_path(jjaek)
    document = Nokogiri::HTML(response.body)
    action = document.at_css("#comment_#{comment.id} [data-comment-moderation-action]")
    expect(response.body).to include("HIDDEN COMMENT SECRET", %(href="#{new_admin_jjaek_comment_restoration_path(jjaek, comment)}"))
    expect(action["href"]).to eq(new_admin_jjaek_comment_restoration_path(jjaek, comment))
    expect(action.text.strip).to eq("숨김 해제")
    expect(response.body).to include("ADMIN OWN SECRET")
    expect(response.body).not_to include("OWN COMMENT INTERNAL NOTE", "moderation_history_comment_#{own_comment.id}")
    expect(document.at_css("#comment_#{own_comment.id} [data-comment-moderation-action]")).to be_nil
    expect(response.body).not_to include(new_admin_jjaek_comment_restoration_path(jjaek, own_comment))
  end

  it "keeps visible and hidden comments separate from the parent hide state" do
    visible_comment = jjaek.comments.create!(user: viewer, content: "VISIBLE COMMENT")
    Comments::Hide.new(comment, actor: admin, public_reason: "other").call!
    Jjaeks::Hide.new(jjaek, actor: admin, public_reason: "other").call!
    sign_in viewer

    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include("VISIBLE COMMENT", "시스템 관리자에 의해 숨겨진 댓글입니다.")
    expect(response.body).not_to include("HIDDEN COMMENT SECRET")
    expect(jjaek.comments.count).to eq(2)
    expect(visible_comment.reload).not_to be_hidden
    expect(comment.reload).to be_hidden
  end

  it "shows newest-first platform and group history to the system administrator only" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other", internal_note: "PLATFORM HIDE NOTE").call!
    Comments::Restore.new(comment, expected_action_id: comment.current_hide_action&.id, actor: admin, public_reason: "Platform restored", internal_note: "PLATFORM RESTORE NOTE").call!
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "History group", group_type: :private_group)
    group_jjaek = author.jjaeks.create!(group:, content: "Group history parent")
    group_comment = group_jjaek.comments.create!(user: author, content: "Group history comment")
    Comments::Hide.new(group_comment, actor: group_admin, public_reason: "other", internal_note: "GROUP HIDE NOTE").call!
    Comments::Restore.new(group_comment, expected_action_id: group_comment.current_hide_action&.id, actor: admin, public_reason: "Platform group restore", internal_note: "PLATFORM GROUP NOTE").call!
    sign_in admin

    get jjaek_path(jjaek)
    document = Nokogiri::HTML(response.body)
    comment_article = document.at_css("#comment_#{comment.id}")
    history = comment_article.at_css("#moderation_history_comment_#{comment.id}")
    expect(history).to be_present
    action = comment_article.at_css("[data-comment-moderation-action]")
    expect(action["href"]).to eq(new_admin_jjaek_comment_hide_path(jjaek, comment))
    expect(comment_article.text).not_to include("콘텐츠 관리", "현재 상태")
    expect(history.css("li").map { |entry| entry["data-moderation-action-id"].to_i }).to eq(comment.moderation_actions.order(created_at: :desc, id: :desc).ids)
    expect(history.css("[data-history-action]").map(&:text)).to eq(%w[복구 숨김])
    expect(history.text).to include("Admin", "시스템 관리자", "PLATFORM HIDE NOTE", "Platform restored", "PLATFORM RESTORE NOTE")
    expect(history.text).to include(I18n.l(comment.moderation_actions.first.created_at, format: :short))

    get jjaek_path(group_jjaek)
    history = Nokogiri::HTML(response.body).at_css("#moderation_history_comment_#{group_comment.id}")
    expect(history.css("li").size).to eq(2)
    expect(history.text).to include("Group admin", "GROUP HIDE NOTE", "Platform group restore", "PLATFORM GROUP NOTE")

    get jjaek_comments_path(group_jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    history = Nokogiri::HTML(response.body).at_css("#moderation_history_comment_#{group_comment.id}")
    expect(history.css("li").map { |entry| entry["data-moderation-action-id"].to_i }).to eq(group_comment.moderation_actions.order(created_at: :desc, id: :desc).ids)
    expect(history.text).to include("GROUP HIDE NOTE", "PLATFORM GROUP NOTE")
    expect(history.css("[data-history-detail='memo']").map(&:text)).to match(
      [ include("PLATFORM GROUP NOTE"), include("GROUP HIDE NOTE") ]
    )

    sign_in author
    get jjaek_path(jjaek)
    expect(response.body).not_to include("moderation_history_comment_#{comment.id}", "PLATFORM HIDE NOTE", "PLATFORM RESTORE NOTE")
    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("moderation_history_comment_#{comment.id}", "PLATFORM HIDE NOTE", "PLATFORM RESTORE NOTE")
    sign_in viewer
    get jjaek_path(jjaek)
    expect(response.body).not_to include("moderation_history_comment_#{comment.id}", "PLATFORM HIDE NOTE", "PLATFORM RESTORE NOTE")
  end

  it "shows only group-origin history to the current Group admin" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Group history", group_type: :private_group)
    group.group_memberships.create!(user: author, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group history parent")
    group_comment = group_jjaek.comments.create!(user: author, content: "Group history comment")
    Comments::Hide.new(group_comment, actor: group_admin, public_reason: "other", internal_note: "GROUP ONLY NOTE").call!
    Comments::Restore.new(group_comment, expected_action_id: group_comment.current_hide_action&.id, actor: admin, public_reason: "Platform restored", internal_note: "PLATFORM ONLY NOTE").call!
    Comments::Hide.new(group_comment, actor: admin, public_reason: "other", internal_note: "PLATFORM HIDE NOTE").call!
    sign_in group_admin

    get jjaek_path(group_jjaek)

    history = Nokogiri::HTML(response.body).at_css("#moderation_history_comment_#{group_comment.id}")
    expect(history.css("li").size).to eq(1)
    expect(history.text).to include("동아리 관리자", "GROUP ONLY NOTE")
    expect(response.body).not_to include("PLATFORM ONLY NOTE", "PLATFORM HIDE NOTE", "Platform restored")

    get jjaek_comments_path(group_jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    history = Nokogiri::HTML(response.body).at_css("#moderation_history_comment_#{group_comment.id}")
    expect(history.css("li").size).to eq(1)
    expect(history.text).to include("동아리 관리자", "GROUP ONLY NOTE")
    expect(response.body).not_to include("PLATFORM ONLY NOTE", "PLATFORM HIDE NOTE", "Platform restored")
  end

  it "fetches visible comments' histories in one query as the panel grows" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other", internal_note: "FIRST COMMENT NOTE").call!
    Comments::Restore.new(comment, expected_action_id: comment.current_hide_action&.id, actor: admin, public_reason: "Restored").call!
    sign_in admin

    history_query_count = lambda do
      moderation_query_count do
        get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      end
    end

    expect(history_query_count.call).to eq(1)
    extra_comments = Array.new(3) do |index|
      extra = jjaek.comments.create!(user: viewer, content: "Extra comment #{index}")
      Comments::Hide.new(extra, actor: admin, public_reason: "other", internal_note: "Extra note #{index}").call!
      Comments::Restore.new(extra, expected_action_id: extra.current_hide_action&.id, actor: admin, public_reason: "Restored").call!
      extra
    end

    expect(history_query_count.call).to eq(1)
    page = Nokogiri::HTML.fragment(response.body)
    expect(page.at_css("#moderation_history_comment_#{comment.id}").text).to include("FIRST COMMENT NOTE")
    extra_comments.each_with_index do |extra, index|
      history = page.at_css("#moderation_history_comment_#{extra.id}")
      expect(history.text).to include("Extra note #{index}")
      expect(history.text).not_to include("FIRST COMMENT NOTE")
    end
  end

  it "fetches current hides and authorized histories in two queries as the hidden panel grows" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other").call!
    sign_in admin

    panel_query_count = lambda do
      moderation_query_count do
        get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      end
    end
    expect(panel_query_count.call).to eq(2)

    hidden_comments = { comment => "other" }
    %w[spam_advertising personal_information service_disruption].each do |reason|
      extra = jjaek.comments.create!(user: viewer, content: "Extra hidden comment")
      Comments::Hide.new(extra, actor: admin, public_reason: reason).call!
      hidden_comments[extra] = reason
    end

    expect(panel_query_count.call).to eq(2)
    page = Nokogiri::HTML.fragment(response.body)
    hidden_comments.each do |record, reason|
      article = page.at_css("#comment_#{record.id}")
      expect(article.text).to include(I18n.t("comments.moderation.hidden_by_platform"), I18n.t("jjaeks.moderation.reasons.#{reason}"))
      expect(article.at_css("[data-comment-moderation-action]")["href"]).to start_with(new_admin_jjaek_comment_restoration_path(jjaek, record))
    end
  end

  it "omits an empty panel when writing is forbidden and keeps one when writing is allowed" do
    comment.destroy!
    sign_in viewer

    get jjaek_path(jjaek)
    expect(response.body).to include(%(id="comments_panel_jjaek_#{jjaek.id}"), %(name="comment[content]"))

    Jjaeks::Hide.new(jjaek, actor: admin, public_reason: "other").call!
    get jjaek_path(jjaek)
    expect(response.body).not_to include(%(id="comments_panel_jjaek_#{jjaek.id}"))

    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(id="comments_panel_home_jjaek_#{jjaek.id}"))
  end

  it "keeps a panel for a hidden Comment even when new writing is forbidden" do
    Comments::Hide.new(comment, actor: admin, public_reason: "other").call!
    Jjaeks::Hide.new(jjaek, actor: admin, public_reason: "other").call!
    sign_in viewer

    get jjaek_path(jjaek)

    expect(response.body).to include(%(id="comments_panel_jjaek_#{jjaek.id}"), "시스템 관리자에 의해 숨겨진 댓글입니다.")
    expect(response.body).not_to include("HIDDEN COMMENT SECRET", %(name="comment[content]"))
  end

  it "removes the panel after the final comment is deleted when writing is forbidden" do
    Jjaeks::Hide.new(jjaek, actor: admin, public_reason: "other").call!
    sign_in author

    delete jjaek_comment_path(jjaek, comment), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include(%(action="replace" target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(id="comments_panel_jjaek_#{jjaek.id}"))
    expect(jjaek.comments.count).to eq(0)
  end

  it "renders platform Action links without inline moderation forms in the Turbo comments panel" do
    sign_in admin
    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(
      %(action="replace" target="comments_panel_home_jjaek_#{jjaek.id}"),
      %(href="#{new_admin_jjaek_comment_hide_path(jjaek, comment)}?return_to=)
    )
    expect(response.body).not_to include(%(name="moderation_action[public_reason]"))
  end

  it "renders Group Action links without inline moderation forms in the Turbo comments panel" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Turbo group", group_type: :private_group)
    group_jjaek = author.jjaeks.create!(group:, content: "Turbo group parent")
    group_comment = group_jjaek.comments.create!(user: author, content: "Turbo group comment")
    sign_in group_admin

    get jjaek_comments_path(group_jjaek),
        params: { comments_context: :group },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include(
      %(href="#{new_jjaek_comment_group_hide_path(group_jjaek, group_comment)}?return_to=)
    )
    expect(response.body).not_to include(%(name="moderation_action[public_reason]"))
  end

  def moderation_query_count
    count = 0
    subscriber = lambda do |*args|
      sql = args.last.fetch(:sql)
      count += 1 if sql.match?(/\A\s*SELECT\b.*\bFROM\s+"moderation_actions"/im)
    end
    ActiveRecord::Base.uncached do
      ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { yield }
    end
    expect(response).to have_http_status(:ok)
    count
  end
end
