require "rails_helper"

RSpec.describe "Cleaning up own content after losing group access", type: :request do
  let!(:user) { User.create!(name: "Former reader", email: "cleanup-reader@example.com", password: "password123!") }
  let!(:owner) { User.create!(name: "Private club owner", email: "cleanup-owner@example.com", password: "password123!") }
  let!(:other) { User.create!(name: "Other private reader", email: "cleanup-other@example.com", password: "password123!") }
  let(:group_type) { :private_group }
  let!(:group) { Group.create!(group_admin: owner, name: "Private original club name", group_type:, lifecycle_status: :active) }
  let!(:membership) { group.group_memberships.create!(user:, status: :active) }
  let!(:other_membership) { group.group_memberships.create!(user: other, status: :active) }
  let!(:own_post) { user.jjaeks.create!(group:, content: "MY GROUP POST") }
  let!(:book) { Book.create!(title: "PRIVATE BOOK METADATA", authors_text: "PRIVATE BOOK AUTHOR") }
  let!(:own_book_post) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, group:, content: "MY BOOK POST") }
  let!(:parent) { other.jjaeks.create!(group:, content: "OTHER PARENT BODY") }
  let!(:own_comment) { parent.comments.create!(user:, content: "MY COMMENT") }
  let!(:foreign_comment) { parent.comments.create!(user: other, content: "OTHER COMMENT BODY") }

  before { sign_in user }

  def leave_group
    delete group_group_membership_path(group, membership)
    expect(response).to redirect_to(groups_path)
  end

  def cleanup_post_ids
    Nokogiri::HTML(response.body).css("tr[id^='history_jjaek_']").map { |node| node["id"].delete_prefix("history_jjaek_").to_i }
  end

  def cleanup_comment_ids
    Nokogiri::HTML(response.body).css("tr[id^='history_comment_']").map { |node| node["id"].delete_prefix("history_comment_").to_i }
  end

  it "requires sign in" do
    sign_out user
    get group_path(group.id)
    expect(response).to redirect_to(new_user_session_path)
  end

  it "denies the restricted detail without actual participation even when own content exists" do
    membership.destroy!
    group.group_membership_events.create!(user:, actor: user, event_type: :requested_to_join)
    get group_path(group.id), params: { user_id: owner.id, content: "jjaeks" }
    expect(response).to redirect_to(groups_path)
    expect(response.body).not_to include(own_post.content, own_book_post.content)
  end

  it "keeps other groups out and does not expose a feed through pagination or forged parameters" do
    other_group = Group.create!(group_admin: owner, name: "ANOTHER SECRET GROUP", group_type: :private_group, lifecycle_status: :active)
    other_group.group_membership_events.create!(user:, actor: user, event_type: :left)
    other_post = user.jjaeks.create!(group: other_group, content: "ANOTHER GROUP POST")
    other_comment = other_post.comments.create!(user:, content: "ANOTHER GROUP COMMENT")
    leave_group

    get group_path(group.id), params: { group_id: other_group.id, user_id: other.id, cursor: "forged" },
        headers: { "X-Feed-Pagination" => "true" }, as: :turbo_stream
    expect(response).to have_http_status(:ok)
    expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
    expect(response.body).not_to include(parent.content, other_post.content, other_group.name)
    get group_path(group.id, content: "comments", group_id: other_group.id)
    expect(cleanup_comment_ids).to eq([ own_comment.id ])
    expect(response.body).not_to include(other_comment.content, other_post.content)
  end

  it "binds deletion returns to the actual content group and ignores a forged group ID" do
    foreign_group = Group.create!(group_admin: owner, name: "Foreign return group", lifecycle_status: :active)
    leave_group
    delete jjaek_path(own_post), params: { return_to: "group_restricted_content", group_id: foreign_group.id }
    expect(response).to redirect_to(group_path(group.id))
    delete jjaek_comment_path(parent, own_comment), params: { return_to: "group_restricted_content", group_id: foreign_group.id }
    expect(response).to redirect_to(group_path(group.id, content: "comments"))
    delete jjaek_path(own_book_post), params: { return_to: group_path(foreign_group) }
    expect(response).to redirect_to(groups_path)
  end

  it "permits only search filters on lookup and return and masks the executed SQL search" do
    term = "PRIVATE_CLEANUP_SEARCH %_'"
    own_post.update!(content: "Before #{term} after")
    own_book_post.update!(content: "Before PRIVATE_CLEANUP_SEARCH AZ' after")
    own_comment.update!(content: "Comment about #{term}")
    leave_group
    allow(ActionController::Parameters).to receive(:action_on_unpermitted_parameters).and_return(:raise)
    output = StringIO.new
    allow(ActiveRecord::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(output))

    get group_path(group.id), params: { q: term, content: "all", page: 2 }

    expect(response).to have_http_status(:ok)
    expect(cleanup_post_ids).to eq([ own_post.id ])
    expect(cleanup_comment_ids).to eq([ own_comment.id ])
    expect(request.filtered_parameters.fetch("q")).to eq("[FILTERED]")
    search_lines = output.string.lines.grep(/ILIKE/)
    expect(search_lines).not_to be_empty
    expect(search_lines).to all(include('["q", "[FILTERED]"]'))

    delete jjaek_path(own_post), params: { return_to: "group_restricted_content", q: term, content: "all", page: 2 }

    expect(response).to redirect_to(group_path(group.id, q: term, content: "all", page: 1))
    expect(output.string).not_to include("PRIVATE_CLEANUP_SEARCH")
  end

  it "links a past card to the existing numeric group route without a separate cleanup page" do
    leave_group
    get groups_path
    card = Nokogiri::HTML(response.body).at_css("[data-past-group-id='#{group.id}']")
    expect(card.at_css("h3 a")["href"]).to eq(group_path(group.id))
    expect(card.text).to include(group.name, I18n.t("groups.past_membership.statuses.left"))
    expect(card.text).not_to include(owner.name, other.name)
    expect(card.at_css("[data-icon='users-round']")).to be_present
    expect(card.css("img, [data-group-members], [data-field='active-member-count']")).to be_empty
    expect(response.body).not_to include("/groups/my_content")
  end

  it "shows registered branding in the restricted heading without exposing internal club information" do
    blob = ActiveStorage::Blob.create!(filename: "private-club.png", content_type: "image/png", byte_size: 123,
      checksum: "1B2M2Y8AsgTpgAmY7PhCfg==", service_name: "test",
      metadata: { analyzed: true, identified: true })
    %w[profile_image cover_image].each do |name|
      ActiveStorage::Attachment.create!(record: group, name:, blob:)
    end
    leave_group
    group.update!(lifecycle_status: :inactive, closure_reason: "PRIVATE CLOSURE REASON", closed_at: Time.current,
                  brand_color: "teal", description: "PRIVATE CLUB DESCRIPTION")

    get group_path(group.id)
    heading = Nokogiri::HTML(response.body).at_css("#group-cleanup-heading")
    profile_path = group_image_path(group, group.profile_image_attachment, size: :detail)
    expect(heading.at_css("img[src='#{profile_path}']")).to be_present
    expect(heading.at_css("img[src='#{group_image_path(group, group.cover_image_attachment, size: :cover)}']")).to be_present
    expect(heading.at_css("[data-group-color='teal']")).to be_present
    expect(heading.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.inactive"))
    expect(heading.css("[data-group-members], [data-field='active-member-count']")).to be_empty
    expect(response.body).not_to include(blob.signed_id, blob.filename.to_s, "PRIVATE CLOSURE REASON", group.description, owner.name, other.name)
  end

  %i[approval_group private_group].each do |type|
    context "after leaving a #{type}" do
      let(:group_type) { type }

      it "shows the current club heading and only own content with safe attachment summaries" do
        leave_group
        group.update!(name: "RENAMED SECRET CLUB", description: "PRIVATE CLUB DESCRIPTION")
        personal = user.jjaeks.create!(content: "PERSONAL POST")
        personal.comments.create!(user:, content: "PERSONAL COMMENT")

        get group_path(group.id, user_id: other.id, jjaek_id: parent.id)

        expect(response).to have_http_status(:ok)
        expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
        expect(cleanup_comment_ids).to eq([ own_comment.id ])
        expect(response.body).to include(own_post.content, own_book_post.content, book.title)
        expect(response.body).not_to include(group.description, parent.content, foreign_comment.content,
                                             book.authors_text, owner.name, other.name, "PERSONAL POST", "PERSONAL COMMENT")
        page = Nokogiri::HTML(response.body)
        heading = page.at_css("#group-cleanup-heading")
        expect(heading.at_css("h1").text).to eq(group.name)
        expect(heading.at_css("[data-group-type]")["data-group-type"]).to eq(type.to_s)
        expect(heading.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
        expect(heading.at_css("[data-field='membership-status']").text.strip).to eq(I18n.t("groups.past_membership.statuses.left"))
        expect(heading.at_css("[data-icon='users-round']")).to be_present
        expect(heading.css("img, [data-group-members], [data-field='active-member-count']")).to be_empty
        expect(page.at_css("main a[data-back-link]")["href"]).to eq(groups_path)
        post_row = page.at_css("#history_jjaek_#{own_book_post.id}")
        expect(post_row.text).to include(I18n.t("admin.user_content.kinds.group_general"))
        expect(post_row.at_css("form[action='#{jjaek_path(own_book_post)}'] input[name='return_to']")["value"]).to eq("group_restricted_content")
        links = page.css("a[href]").map { |link| link["href"] }
        expect(links).not_to include(group_path(group), jjaek_path(own_post), jjaek_path(parent), book_path(book), edit_jjaek_path(own_post))

        get group_path(group.id, content: "comments", user_id: other.id)

        expect(cleanup_comment_ids).to eq([ own_comment.id ])
        expect(response.body).to include(own_comment.content)
        expect(response.body).not_to include(parent.content, foreign_comment.content, other.name, "PERSONAL COMMENT")
      end
    end
  end

  %i[remove ban].each do |action|
    it "includes own content after a group admin performs #{action}" do
      sign_in owner
      if action == :remove
        delete remove_group_group_membership_path(group, membership)
      else
        post group_group_membership_member_bans_path(group, membership), params: {
          moderation_action: { public_reason: "Repeated rule violations" }
        }
      end
      expect(response).to redirect_to(group_members_path(group))
      expect(GroupMembership.exists?(membership.id)).to be(false)
      expect(group.group_member_bans.exists?(user:)).to be(true) if action == :ban
      sign_in user

      get group_path(group.id)
      expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
      get group_path(group.id, content: "comments")
      expect(cleanup_comment_ids).to eq([ own_comment.id ])
    end
  end

  it "keeps the general detail when membership activity and group operation are suspended" do
    membership.update!(moderation_status: :activity_suspended)
    group.update!(operation_suspended_at: Time.current)
    get group_path(group.id)
    expect(cleanup_post_ids).to be_empty
    expect(response.body).to include(own_post.content, parent.content)
    get group_path(group.id, content: "comments")
    expect(cleanup_comment_ids).to be_empty
  end

  context "with an active public group" do
    let(:group_type) { :public_group }

    it "excludes content after leaving because the group remains readable" do
      leave_group
      get group_path(group.id)
      expect(cleanup_post_ids).to be_empty
      get group_path(group.id, content: "comments")
      expect(cleanup_comment_ids).to be_empty
    end

    it "lets a banned reader delete their own posts and comments without exposing other content" do
      own_post.comments.create!(user: other, content: "KEPT COMMENT ON OWN POST")
      GroupMemberBans::Ban.new(membership, actor: owner, public_reason: "Repeated rule violations").call!

      get group_path(group.id)
      expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
      expect(response.body).not_to include(parent.content, "KEPT COMMENT ON OWN POST")

      get group_path(group.id, content: "comments")
      expect(cleanup_comment_ids).to eq([ own_comment.id ])
      expect(response.body).not_to include(parent.content, foreign_comment.content)

      delete jjaek_path(own_post), params: { return_to: "group_restricted_content" }
      expect(response).to redirect_to(group_path(group.id))
      expect(own_post.reload).to be_deleted
      expect(own_post.comments.pluck(:content)).to eq([ "KEPT COMMENT ON OWN POST" ])

      delete jjaek_comment_path(parent, own_comment), params: { return_to: "group_restricted_content" }
      expect(response).to redirect_to(group_path(group.id, content: "comments"))
      expect(Comment.exists?(own_comment.id)).to be(false)
      expect(foreign_comment.reload).to be_persisted
    end
  end

  it "rechecks current access after rejoining" do
    leave_group
    get group_path(group.id)
    expect(cleanup_post_ids).to include(own_post.id)
    group.group_memberships.create!(user:, status: :active)
    get group_path(group.id)
    expect(cleanup_post_ids).to be_empty
  end

  context "with an approval group" do
    let(:group_type) { :approval_group }

    it "keeps the permitted reapplication and pending cancellation actions" do
      leave_group
      get group_path(group.id)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#group-cleanup-heading form[action='#{group_group_memberships_path(group.id)}']")).to be_present

      post group_group_memberships_path(group.id)
      pending = group.group_memberships.find_by!(user:)
      expect(pending).to be_pending

      get group_path(group.id)
      heading = Nokogiri::HTML(response.body).at_css("#group-cleanup-heading")
      expect(heading.text).to include(I18n.t("group_memberships.statuses.pending"))
      expect(heading.at_css("form[action='#{group_group_membership_path(group.id, pending)}'] input[value='delete']")).to be_present
      expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
    end
  end

  it "shows one ordered collection in both layouts and filters by type, text and status" do
    own_post.update!(created_at: 4.days.ago)
    own_book_post.update!(created_at: 3.days.ago)
    own_comment.update!(created_at: 2.days.ago)
    source = other.jjaeks.create!(content: "ORIGINAL SOURCE")
    requote = user.jjaeks.create!(group:, quoted_jjaek: source, content: "MY REQUOTE", created_at: 1.day.ago)
    leave_group

    get group_path(group.id), params: { sort: "oldest", status: "active" }
    page = Nokogiri::HTML(response.body)
    expected_ids = [ "history_jjaek_#{own_post.id}", "history_jjaek_#{own_book_post.id}",
                     "history_comment_#{own_comment.id}", "history_jjaek_#{requote.id}" ]
    expect(page.css("tbody tr[id^='history_']").map { |row| row["id"] }).to eq(expected_ids)
    expect(page.css("li[id^='history_card_']").map { |card| card["id"].sub("history_card_", "history_") }).to eq(expected_ids)
    expect(page.css("tbody tr[id^='history_'] a, li[id^='history_card_'] a")).to be_empty

    get group_path(group.id), params: { content: "jjaeks", q: "  book post  " }
    expect(cleanup_post_ids).to eq([ own_book_post.id ])
    expect(cleanup_comment_ids).to be_empty

    get group_path(group.id), params: { content: "requote", q: "ORIGINAL SOURCE" }
    expect(cleanup_post_ids).to be_empty
    expect(cleanup_comment_ids).to be_empty
  end

  it "does not expose quote sources when showing the author's own independent body" do
    source_book = Book.create!(title: "RESTRICTED QUOTE SOURCE BOOK")
    source = create_jjaek_with_books(legacy_source_kind: "book", books: [ source_book ], user: other, content: "RESTRICTED QUOTE SOURCE")
    quote = user.jjaeks.create!(group:, quoted_jjaek: source, content: "MY INDEPENDENT QUOTE BODY")
    source.update!(visibility: :private_jjaek)
    leave_group

    get group_path(group.id), params: { content: "requote" }

    expect(cleanup_post_ids).to eq([ quote.id ])
    expect(response.body).to include(quote.content)
    expect(response.body).not_to include(source.content, source_book.title, other.name)
    expect(JjaekPolicy.new(user, quote).view_quoted_source?).to be(false)
    get jjaek_path(quote)
    expect(response).to have_http_status(:not_found)

    filters = { content: "requote", q: "INDEPENDENT", sort: "oldest", per_page: 50, page: 1 }
    delete jjaek_path(quote), params: filters.merge(return_to: "group_restricted_content")
    expect(response).to redirect_to(group_path(group.id, filters))
    expect(Jjaek.exists?(quote.id)).to be(false)
  end

  %i[html turbo_stream].each do |format|
    %i[jjaek book comment].each do |kind|
      it "deletes an own #{kind} through #{format} and returns to the correct cleanup list" do
        leave_group
        target = { jjaek: own_post, book: own_book_post, comment: own_comment }.fetch(kind)
        if kind == :comment
          delete jjaek_comment_path(parent, target), params: { return_to: "group_restricted_content" }, as: format
          expect(response).to redirect_to(group_path(group.id, content: "comments"))
          expect(Comment.exists?(target.id)).to be(false)
        else
          delete jjaek_path(target), params: { return_to: "group_restricted_content" }, as: format
          expect(response).to redirect_to(group_path(group.id))
          expect(Jjaek.exists?(target.id)).to be(false)
        end
        expect(response).to have_http_status(:see_other)
        follow_redirect!
        expect(response).to have_http_status(:ok)
        expect(kind == :comment ? cleanup_comment_ids : cleanup_post_ids).not_to include(target.id)
      end
    end
  end

  it "preserves a tombstone and existing comments and allows cleaning up own comments on that tombstone" do
    reply = own_post.comments.create!(user: other, content: "PRESERVED OTHER REPLY")
    own_reply = own_post.comments.create!(user:, content: "MY TOMBSTONE REPLY")
    leave_group

    delete jjaek_path(own_post), params: { return_to: "group_restricted_content" }

    expect(response).to redirect_to(group_path(group.id))
    expect(own_post.reload).to be_deleted
    expect(own_post.content).to eq("")
    expect(own_post.comments).to contain_exactly(reply, own_reply)
    get group_path(group.id)
    expect(cleanup_post_ids).not_to include(own_post.id)
    get group_path(group.id, content: "comments")
    expect(cleanup_comment_ids).to contain_exactly(own_comment.id, own_reply.id)
    expect(response.body).to include(own_reply.content)
    expect(response.body).not_to include(reply.content)
    delete jjaek_comment_path(own_post, own_reply), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(group_path(group.id, content: "comments"))
    expect(own_post.reload).to be_deleted
    expect(own_post.comments).to contain_exactly(reply)
    delete jjaek_path(own_post), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(root_path)
    expect(own_post.reload).to be_deleted
  end

  it "retains moderation boundaries for hidden posts, hidden comments, and comments on hidden parents" do
    Jjaeks::Hide.new(own_post, actor: owner, public_reason: "other", internal_note: "PRIVATE POST AUDIT").call!
    Comments::Hide.new(own_comment, actor: owner, public_reason: "other", internal_note: "PRIVATE COMMENT AUDIT").call!
    Jjaeks::Hide.new(parent, actor: owner, public_reason: "other").call!
    plain_comment = parent.comments.create!(user:, content: "COMMENT ON HIDDEN PARENT")
    audit_ids = ModerationAction.order(:id).pluck(:id)
    leave_group

    get group_path(group.id)
    expect(cleanup_post_ids).to include(own_post.id)
    expect(response.body).to include(I18n.t("groups.restricted_content.hidden"))
    expect(response.body).not_to include(own_post.content, "PRIVATE POST AUDIT")
    get group_path(group.id, content: "comments")
    expect(cleanup_comment_ids).to contain_exactly(own_comment.id, plain_comment.id)
    expect(response.body).not_to include(own_comment.content, plain_comment.content, parent.content, "PRIVATE COMMENT AUDIT")
    delete jjaek_path(own_post), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(group_path(group.id))
    delete jjaek_comment_path(parent, own_comment), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(group_path(group.id, content: "comments"))
    expect(ModerationAction.order(:id).pluck(:id)).to eq(audit_ids)
  end

  it "excludes hidden content from search and summarizes only visible attachments" do
    hidden_book = Book.create!(title: "HIDDEN ATTACHED BOOK")
    hidden = create_jjaek_with_books(user:, group:, books: [ hidden_book ], content: "HIDDEN POST SEARCH TOKEN")
    hidden_comment = own_post.comments.create!(user:, content: "HIDDEN COMMENT SEARCH TOKEN")
    Jjaeks::Hide.new(hidden, actor: owner, public_reason: "other").call!
    Comments::Hide.new(hidden_comment, actor: owner, public_reason: "other").call!
    Jjaeks::Hide.new(parent, actor: owner, public_reason: "other").call!

    [ [ hidden, 900.kilobytes ], [ own_book_post, 120.kilobytes ] ].each do |post_record, bytes|
      blob = ActiveStorage::Blob.create!(filename: "photo.webp", content_type: "image/webp", byte_size: bytes,
        checksum: "1B2M2Y8AsgTpgAmY7PhCfg==", service_name: "test",
        metadata: { jjaek_photo: true, analyzed: true, identified: true })
      ActiveStorage::Attachment.create!(record: post_record, name: "photos", blob:)
    end
    leave_group

    get group_path(group.id)
    expect(response.body).to include(book.title, "120KB")
    expect(response.body).not_to include(hidden_book.title, "900KB", hidden.content, hidden_comment.content, own_comment.content)

    get group_path(group.id), params: { status: "hidden" }
    expect(cleanup_post_ids).to eq([ hidden.id ])
    expect(cleanup_comment_ids).to contain_exactly(hidden_comment.id, own_comment.id)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#history_comment_#{own_comment.id}").text).to include(I18n.t("content_statuses.hidden"))
    expect(page.css("tbody [data-field='metadata']")).to be_empty

    [ hidden.content, hidden_comment.content, own_comment.content ].each do |term|
      get group_path(group.id), params: { q: term }
      expect(cleanup_post_ids).to be_empty
      expect(cleanup_comment_ids).to be_empty
    end
  end

  it "preserves the filters and returns to the last valid page after deletion" do
    29.times do |index|
      parent.comments.create!(user:, content: "MATCHING COMMENT #{index}", created_at: (index + 2).days.ago)
    end
    own_comment.update!(content: "MATCHING COMMENT TO DELETE")
    leave_group
    filters = { content: "comments", q: "MATCHING COMMENT", status: "active", sort: "oldest", per_page: 30, page: 1 }
    extra_comment = parent.comments.create!(user:, content: "MATCHING COMMENT ON LAST PAGE")

    get group_path(group.id), params: filters.merge(page: 2)
    expect(cleanup_comment_ids).to eq([ extra_comment.id ])
    form = Nokogiri::HTML(response.body).at_css("#history_comment_#{extra_comment.id} form")
    posted = form.css("input[type='hidden']").to_h { |field| [ field["name"], field["value"] ] }
    expect(posted).to include(filters.merge(page: 2).stringify_keys.transform_values(&:to_s))

    delete form["action"], params: posted.merge("host" => "example.org", "group_id" => group.id + 1)
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(group_path(group.id, filters))
    follow_redirect!
    expect(cleanup_comment_ids.size).to eq(30)
    expect(Comment.exists?(extra_comment.id)).to be(false)
  end

  it "keeps the restricted heading and empty list after the final deletion" do
    leave_group
    delete jjaek_path(own_post), params: { return_to: "group_restricted_content" }
    delete jjaek_path(own_book_post), params: { return_to: "group_restricted_content" }
    delete jjaek_comment_path(parent, own_comment), params: { return_to: "group_restricted_content", content: "all" }
    expect(response).to redirect_to(group_path(group.id, content: "all"))
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(group.name, I18n.t("groups.restricted_content.empty"))
    expect(cleanup_post_ids).to be_empty
    expect(cleanup_comment_ids).to be_empty
  end

  it "does not grant access, edit, create, or other-author deletion permissions" do
    leave_group
    get group_path(group)
    expect(response).to have_http_status(:ok)
    expect(cleanup_post_ids).to contain_exactly(own_post.id, own_book_post.id)
    get content_group_path(group)
    expect(response).to redirect_to(root_path)
    get root_path
    expect(response.body).not_to include(own_post.content, own_book_post.content, parent.content)
    get user_path(user)
    expect(response.body).not_to include(own_post.content, own_book_post.content, parent.content)
    [ own_post, parent ].each do |record|
      get jjaek_path(record)
      expect(response).to have_http_status(:not_found)
    end
    get jjaek_comments_path(parent), as: :turbo_stream
    expect(response).to have_http_status(:not_found)
    get edit_jjaek_path(own_post)
    expect(response).to have_http_status(:not_found)
    patch jjaek_path(own_post), params: { jjaek: { edit_version: own_post.edit_version, content: "UNAUTHORIZED EDIT" } }
    expect(response).to have_http_status(:not_found)
    patch jjaek_comment_path(parent, own_comment), params: { comment: { content: "UNAUTHORIZED EDIT" } }
    expect(response).to have_http_status(:not_found)
    post group_jjaeks_path(group), params: { jjaek: { content: "UNAUTHORIZED CREATE" } }
    expect(response).to have_http_status(:not_found)
    post jjaek_comments_path(parent), params: { comment: { content: "UNAUTHORIZED CREATE" } }
    expect(response).to have_http_status(:not_found)
    delete jjaek_path(parent), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(root_path)
    delete jjaek_comment_path(parent, foreign_comment), params: { return_to: "group_restricted_content" }
    expect(response).to redirect_to(root_path)
    expect(own_post.reload.content).to eq("MY GROUP POST")
    expect(own_comment.reload.content).to eq("MY COMMENT")
    expect(parent.reload.content).to eq("OTHER PARENT BODY")
    expect(foreign_comment.reload.content).to eq("OTHER COMMENT BODY")
    expect(Jjaek.exists?(content: "UNAUTHORIZED CREATE")).to be(false)
    expect(Comment.exists?(content: "UNAUTHORIZED CREATE")).to be(false)

    sign_in other
    get group_path(group.id, user_id: user.id)
    expect(cleanup_post_ids).to be_empty
    get group_path(group.id, content: "comments", user_id: user.id)
    expect(cleanup_comment_ids).to be_empty
    expect(Nokogiri::HTML(response.body).at_css("#group-cleanup-heading")).to be_nil
  end

  [ "https://example.org/steal", "//example.org/steal", "/admin/users" ].each do |destination|
    it "does not accept #{destination} as an arbitrary cleanup return destination" do
      leave_group
      delete jjaek_path(own_book_post), params: { return_to: destination }
      expect(response).to redirect_to(groups_path)
      delete jjaek_comment_path(parent, own_comment), params: { return_to: destination }
      expect(response).to redirect_to(groups_path)
    end
  end

  %i[jjaeks comments].each do |section|
    it "paginates #{section} without loading the full cleanup collection" do
      51.times do |index|
        if section == :comments
          parent.comments.create!(user:, content: "PAGINATED COMMENT #{index}")
        else
          user.jjaeks.create!(group:, content: "PAGINATED POST #{index}")
        end
      end
      leave_group
      get group_path(group.id), params: { content: section, per_page: 50, user_id: other.id, host: "example.org", return_to: "https://example.org/steal" }
      first_ids = section == :comments ? cleanup_comment_ids : cleanup_post_ids
      expect(first_ids.size).to eq(50)
      next_link = Nokogiri::HTML(response.body).css("a[href]").find { |link| link.text == I18n.t("pagination.next") }
      expect(next_link["href"]).to include("page=2")
      expect(next_link["href"]).to start_with(group_path(group.id))
      expect(next_link["href"]).not_to include("user_id", "example.org", "return_to")
      get next_link["href"]
      remaining_ids = section == :comments ? cleanup_comment_ids : cleanup_post_ids
      expect(first_ids & remaining_ids).to be_empty
      expected_ids = section == :comments ? user.comments.where(jjaek: parent).ids : user.jjaeks.where(group:).ids
      expect(first_ids + remaining_ids).to match_array(expected_ids)
    end
  end
end
