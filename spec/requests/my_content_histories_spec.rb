require "rails_helper"

RSpec.describe "My content history", type: :request do
  let(:reader) { User.create!(name: "History reader", email: "history-reader@example.com", password: "password123!") }
  let(:other) { User.create!(name: "Other reader", email: "history-other@example.com", password: "password123!") }
  let(:admin) { User.create!(name: "Admin", email: "history-admin@example.com", password: "password123!", global_admin: true) }
  let(:group) { Group.create!(name: "History club", group_admin: other, group_type: :private_group, lifecycle_status: :active) }
  let(:source) { other.jjaeks.create!(content: "Other writer's original") }

  def document
    Nokogiri::HTML(response.body)
  end

  def history_id(record)
    ActionView::RecordIdentifier.dom_id(record, :history)
  end

  def history_ids
    document.css("tbody > tr[id^='history_']").map { |row| row["id"] }
  end

  def expect_history_cards_to_match_rows
    page = document
    rows = page.css("tbody > tr[id^='history_']")
    cards = page.css("li[id^='history_card_']")
    expect(cards.map { |card| card["id"].sub("history_card_", "history_") }).to eq(rows.map { |row| row["id"] })
    cards.zip(rows).each do |card, row|
      expect(card.at_css("[data-field='body']").text.squish).to eq(row.at_css("[data-field='body']").text.squish)
      expect(card.at_css("a")["href"]).to eq(row.at_css("a")["href"])
    end
  end

  it "requires sign-in and puts the personal entry point on the owner's profile" do
    get account_content_history_path
    expect(response).to redirect_to(new_user_session_path)
    get group_my_content_history_path(group)
    expect(response).to redirect_to(new_user_session_path)

    sign_in reader
    get user_path(reader)
    expect(document.at_css("a[href='#{account_content_history_path}']")).to be_present
    get user_path(other)
    expect(document.at_css("a[href='#{account_content_history_path}']")).to be_nil
  end

  it "lists only the current writer's posts, requotes, and comments in the route's space" do
    group.group_memberships.create!(user: reader, status: :active)
    other_group = Group.create!(name: "Other club", group_admin: reader, lifecycle_status: :active)
    personal_post = reader.jjaeks.create!(content: "Personal post", visibility: :private_jjaek)
    personal_quote = reader.jjaeks.create!(quoted_jjaek: source, content: "Personal quote")
    personal_comment = source.comments.create!(user: reader, content: "Personal comment")
    club_post = reader.jjaeks.create!(group:, content: "Club post")
    club_quote = reader.jjaeks.create!(group:, quoted_jjaek: source, content: "Club quote")
    club_comment = other.jjaeks.create!(group:, content: "Other writer's club post")
      .comments.create!(user: reader, content: "Club comment")
    reader.jjaeks.create!(group: other_group, content: "Post in another club")
    club_post.comments.create!(user: other, content: "Received comment")
    sign_in reader

    get account_content_history_path, params: { user_id: other.id, group_id: group.id, location: "group" }
    expect(response).to have_http_status(:ok)
    expect(history_ids).to match_array([ personal_post, personal_quote, personal_comment ].map { |record| history_id(record) })
    expect_history_cards_to_match_rows
    quote_card = document.at_css("#history_card_jjaek_#{personal_quote.id}")
    expect(quote_card.at_css("header time + [data-field='status']").text.strip).to eq(I18n.t("content_statuses.active"))
    expect(quote_card.at_css("[data-field='excerpt'].truncate")).to be_present
    expect(quote_card.at_css("[data-field='metadata'] p.truncate")).to be_present
    expect(document.at_css("##{history_id(personal_quote)} [data-field='excerpt'].whitespace-pre-wrap")).to be_present
    expect(document.at_css("select[name='location']")).to be_nil
    expect(document.css("[aria-labelledby='my-content-history-title'] th").size).to eq(5)

    get group_path(group)
    history_link = document.at_css("a[href='#{group_my_content_history_path(group)}']")
    expect(history_link.ancestors("section").first.at_css("h2").text).to eq(I18n.t("groups.jjaeks.title"))

    get group_my_content_history_path(group), params: { user_id: other.id, group_id: other_group.id, location: "personal" }
    expect(response).to have_http_status(:ok)
    header = document.at_css("#my-content-history-title").ancestors("header").first
    expect(header.text.squish).to eq("#{group.name} #{I18n.t('my_content_history.group_title')} #{reader.name}")
    author = header.at_css("a[href='#{user_path(reader)}']")
    expect(author.text.strip).to eq(reader.name)
    expect(author.at_css("img")).to be_present
    expect(history_ids).to match_array([ club_post, club_quote, club_comment ].map { |record| history_id(record) })
    expect_history_cards_to_match_rows
  end

  it "combines kind and literal content search with either creation order" do
    group.group_memberships.create!(user: reader, status: :active)
    older_post = reader.jjaeks.create!(content: "Marker_50% older", created_at: 2.days.ago)
    newer_post = reader.jjaeks.create!(content: "Marker_50% newer", created_at: 1.day.ago)
    reader.jjaeks.create!(content: "MarkerX50 match only with wildcard")
    reader.jjaeks.create!(group:, content: "Marker_50% in a club")
    quote = reader.jjaeks.create!(quoted_jjaek: source, content: "Marker_50% quote")
    comment = source.comments.create!(user: reader, content: "Marker_50% comment")
    sign_in reader
    filters = { q: " marker_50% " }

    get account_content_history_path, params: filters.merge(content: "jjaeks", sort: "oldest")
    expect(history_ids).to eq([ history_id(older_post), history_id(newer_post) ])
    get account_content_history_path, params: filters.merge(content: "jjaeks", sort: "recent")
    expect(history_ids).to eq([ history_id(newer_post), history_id(older_post) ])
    get account_content_history_path, params: filters.merge(content: "requote")
    expect(history_ids).to eq([ history_id(quote) ])
    get account_content_history_path, params: filters.merge(content: "comments")
    expect(history_ids).to eq([ history_id(comment) ])
  end

  it "searches posts and comments together when the literal text contains an apostrophe" do
    post = reader.jjaeks.create!(content: "Reader's notes", created_at: 2.days.ago)
    comment = source.comments.create!(user: reader, content: "A reader's reply", created_at: 1.day.ago)
    reader.jjaeks.create!(content: "Readers without an apostrophe")
    sign_in reader

    get account_content_history_path, params: { q: "reader's" }

    expect(history_ids).to eq([ history_id(comment), history_id(post) ])
  end

  it "filters q from the logged parameters and path while still applying the search" do
    term = "AUD-08 & search privacy"
    matching_post = reader.jjaeks.create!(content: "Notes about #{term}")
    reader.jjaeks.create!(content: "An unrelated post")
    sign_in reader

    get account_content_history_path, params: { q: term, query: "keep-query", search_q: "keep-search-q" }

    expect(response).to have_http_status(:ok)
    expect(history_ids).to eq([ history_id(matching_post) ])
    logged_params = { "q" => "[FILTERED]", "query" => "keep-query", "search_q" => "keep-search-q" }
    expect(request.filtered_parameters).to include(logged_params)
    expect(Rack::Utils.parse_query(request.filtered_path.split("?", 2).last)).to eq(logged_params)
  end

  it "preserves club history filters through comment navigation and masks the return URL in logs" do
    group.group_memberships.create!(user: reader, status: :active)
    parent = other.jjaeks.create!(group:, content: "Club thread")
    comment = parent.comments.create!(user: reader, content: "Comment to open")
    Comment.insert_all!(Array.new(50) do |index|
      { jjaek_id: parent.id, user_id: reader.id, content: "Earlier comment to open #{index}", created_at: 1.day.ago }
    end)
    sign_in reader
    path = group_my_content_history_path(group)
    filters = { content: "comments", q: "to open", sort: "oldest", per_page: 50 }
    origin = group_my_content_history_path(group, filters)

    get origin
    expect(history_ids.size).to eq(50)
    next_page = group_my_content_history_path(group, filters.merge(page: 2))
    expect(document.at_css("a[href='#{next_page}']")).to be_present
    get next_page
    expect(history_ids).to eq([ history_id(comment) ])
    expect_history_cards_to_match_rows

    form = document.at_css("form[action='#{path}']")
    expect(form.at_css("input[type='submit']:not([name])")).to be_present
    expect(form.css("select[name='per_page'] option").map { |option| option["value"] }).to eq(%w[30 50 100])
    expect(form.at_css("select[name='per_page'] option[selected]")["value"]).to eq("50")
    expect(form.at_css("input[name='page']")).to be_nil
    reset_link = form.css("a").find { |link| link.text.strip == I18n.t("admin.user_content.filters.reset") }
    expect(reset_link["href"]).to eq(path)

    kind_link = document.css("nav[aria-label='#{I18n.t('my_content_history.kind')}'] a")
      .find { |link| link.text.strip == I18n.t("my_content_history.kinds.all") }
    kind_uri = URI.parse(kind_link["href"])
    expect(kind_uri.path).to eq(path)
    expect(Rack::Utils.parse_query(kind_uri.query)).to eq("content" => "all", "per_page" => "50", "q" => "to open", "sort" => "oldest")

    detail = URI.parse(document.at_css("##{history_id(comment)} a")["href"])
    expect(detail.path).to eq(jjaek_path(parent))
    expect(detail.fragment).to eq("comment_#{comment.id}")
    get "#{detail.path}?#{detail.query}"
    expect(response).to have_http_status(:ok)
    expect(request.filtered_parameters.fetch("return_to")).to eq("[FILTERED]")
    expect(Rack::Utils.parse_query(request.filtered_path.split("?", 2).last).fetch("return_to")).to eq("[FILTERED]")
    expect(document.at_css("##{detail.fragment}")).to be_present
    back_path = document.at_css("a[data-jjaek-back]")["href"]
    expect(back_path).to eq(next_page)
    get back_path
    expect(response).to have_http_status(:ok)
    expect(history_ids).to eq([ history_id(comment) ])
  end

  it "drops private club records when the writer loses membership" do
    membership = group.group_memberships.create!(user: reader, status: :active)
    post = reader.jjaeks.create!(group:, content: "Club-only post")
    comment = post.comments.create!(user: reader, content: "Club-only comment")
    deleted_post = reader.jjaeks.create!(group:, content: "Deleted club post")
    deleted_post.comments.create!(user: other, content: "Preserved club discussion")
    deleted_post.destroy_or_tombstone!
    sign_in reader

    get group_my_content_history_path(group)
    expect(history_ids).to match_array([ history_id(post), history_id(comment) ])
    get group_my_content_history_path(group), params: { status: "deleted" }
    expect(history_ids).to eq([ history_id(deleted_post) ])

    membership.destroy!
    get account_content_history_path, params: { q: "Club-only" }
    expect(history_ids).to be_empty
    expect(response.body).not_to include(post.content, comment.content)
    get account_content_history_path, params: { status: "deleted" }
    expect(history_ids).to be_empty
    get group_my_content_history_path(group), params: { q: "Club-only" }
    expect(response).to have_http_status(:not_found)
    get group_my_content_history_path(group), params: { status: "deleted" }
    expect(response).to have_http_status(:not_found)
  end

  it "keeps legacy private club records out of the administrator's personal history while allowing investigation" do
    membership = group.group_memberships.create!(user: reader, status: :active)
    post = reader.jjaeks.create!(group:, content: "Legacy club post")
    comment = post.comments.create!(user: reader, content: "Legacy club comment")
    deleted_post = reader.jjaeks.create!(group:, content: "Legacy deleted club post")
    deleted_post.comments.create!(user: other, content: "Preserved club discussion")
    deleted_post.destroy_or_tombstone!
    membership.update_column(:user_id, admin.id)
    [ post, comment, deleted_post ].each { |record| record.update_column(:user_id, admin.id) }
    sign_in admin

    get account_content_history_path
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(post.content, comment.content)
    get account_content_history_path, params: { status: "deleted" }
    expect(response).to have_http_status(:not_found)
    get group_my_content_history_path(group)
    expect(response).to have_http_status(:not_found)
    get group_my_content_history_path(group), params: { status: "deleted" }
    expect(response).to have_http_status(:not_found)

    get content_admin_user_path(admin), params: { location: "group" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(post.content, comment.content)
  end

  it "only shows readable hidden history and preserves comments on readable deleted posts" do
    group.group_memberships.create!(user: reader, status: :active)
    hidden_post = reader.jjaeks.create!(content: "My hidden post")
    hidden_comment = hidden_post.comments.create!(user: reader, content: "My hidden comment")
    Jjaeks::Hide.new(hidden_post, actor: admin, public_reason: "other").call!
    Comments::Hide.new(hidden_comment, actor: admin, public_reason: "other").call!

    club_quote = reader.jjaeks.create!(group:, quoted_jjaek: source, content: "My hidden club quote")
    club_comment = club_quote.comments.create!(user: reader, content: "Comment under my quote")
    Jjaeks::Hide.new(club_quote, actor: other, public_reason: "other").call!

    deleted_post = reader.jjaeks.create!(content: "My deleted post")
    remaining_comment = deleted_post.comments.create!(user: reader, content: "My surviving comment")
    deleted_post.destroy_or_tombstone!
    sign_in reader

    readable_records = [ hidden_post, hidden_comment, remaining_comment ]
    get account_content_history_path
    expect(history_ids).to match_array(readable_records.map { |record| history_id(record) })
    [ hidden_post, hidden_comment ].each do |record|
      row = document.at_css("##{history_id(record)}")
      expect(row.text).to include(I18n.t("content_statuses.hidden"), record.content)
    end
    expect(document.at_css("##{history_id(hidden_comment)} [data-field='metadata']")).to be_nil
    expect(document.at_css("##{history_id(remaining_comment)} [data-field='metadata']")).to be_nil

    get account_content_history_path, params: { status: "hidden" }
    expect(history_ids).to match_array([ hidden_post, hidden_comment ].map { |record| history_id(record) })
    link = document.at_css("##{history_id(hidden_comment)} a")
    expect(Rack::Utils.parse_query(URI.parse(link["href"]).query)["return_to"]).to eq(account_content_history_path(status: "hidden"))

    get group_my_content_history_path(group)
    expect(history_ids).to match_array([ history_id(club_quote), history_id(club_comment) ])
    expect(document.at_css("##{history_id(club_quote)} [data-field='metadata']").text).to include(other.name, source.content)
    expect(document.at_css("##{history_id(club_comment)} [data-field='metadata']")).to be_nil

    source.update!(visibility: :private_jjaek)
    get group_my_content_history_path(group)
    expect(history_ids).to be_empty
    expect(response.body).not_to include(club_quote.content, club_comment.content, source.content)

    source.destroy_or_tombstone!
    get group_my_content_history_path(group), params: { content: "requote" }
    expect(history_ids).to eq([ history_id(club_quote) ])
    expect(document.at_css("##{history_id(club_quote)} [data-field='metadata']")).to be_nil
  end

  it "does not include a platform-hidden group parent's excerpt in the administrator's own comment history" do
    group.group_memberships.create!(user: reader, status: :active)
    parent = reader.jjaeks.create!(group:, content: "PLATFORM HIDDEN HISTORY PARENT")
    reply = parent.comments.create!(user: other, content: "Administrator's own reply")
    Jjaeks::Hide.new(parent, actor: admin, public_reason: "other").call!
    Comments::Hide.new(reply, actor: admin, public_reason: "other").call!
    sign_in other

    get group_my_content_history_path(group), params: { status: "hidden", q: reply.content }
    expect(history_ids).to eq([ history_id(reply) ])
    row = document.at_css("##{history_id(reply)}")
    expect(row.text).to include(reply.content)
    expect(row.text).not_to include(parent.content, reader.name)
    expect(row.at_css("[data-field='metadata']")).to be_nil
  end

  it "summarizes attached books in posting order and shows the photo count and total size" do
    second = Book.create!(title: "Second attached book")
    first = Book.create!(title: "First attached book")
    multi_book = create_jjaek_with_books(user: reader, books: [ first, second ], content: "Books and photos")
    single_book = create_jjaek_with_books(user: reader, books: [ second ], content: "One attached book")
    plain = reader.jjaeks.create!(content: "No attachments")
    [ 1.megabyte, 250.kilobytes ].each do |bytes|
      blob = ActiveStorage::Blob.create!(filename: "photo.webp", content_type: "image/webp",
        byte_size: bytes, checksum: "1B2M2Y8AsgTpgAmY7PhCfg==", service_name: "test",
        metadata: { jjaek_photo: true, analyzed: true, identified: true })
      ActiveStorage::Attachment.create!(record: multi_book, name: "photos", blob:)
    end
    sign_in reader

    get account_content_history_path
    summary = document.at_css("##{history_id(multi_book)} [data-field='metadata']")
    expect(summary.element_children.map { |label| label.text.strip }).to eq([
      I18n.t("admin.user_content.metadata.multiple_books", title: first.title, count: 1),
      "사진 2장 · 합계 1.24MB"
    ])
    expect(document.at_css("##{history_id(single_book)} [data-field='metadata']").text.strip).to eq(second.title)
    expect(document.at_css("##{history_id(plain)} [data-field='metadata']")).to be_nil
  end

  it "summarizes a readable parent without matching it in search and omits it once hidden" do
    comment = source.comments.create!(user: reader, content: "My own comment")
    sign_in reader

    get account_content_history_path, params: { content: "comments" }
    summary = document.at_css("##{history_id(comment)} [data-field='metadata']")
    expect(summary.text.strip).to eq(I18n.t("admin.user_content.metadata.source", author: other.name, content: source.content))

    get account_content_history_path, params: { content: "comments", q: source.content }
    expect(history_ids).to be_empty

    Jjaeks::Hide.new(source, actor: admin, public_reason: "other").call!
    get account_content_history_path, params: { content: "comments" }
    expect(history_ids).to eq([ history_id(comment) ])
    expect(document.at_css("##{history_id(comment)} [data-field='metadata']")).to be_nil
    expect(response.body).not_to include(source.content)

    source.update!(visibility: :private_jjaek)
    get account_content_history_path, params: { content: "comments" }
    expect(history_ids).to be_empty
  end

  it "lists only retained deleted posts by the writer and never renders or searches their bodies" do
    deleted = reader.jjaeks.create!(content: "Deleted post with a discussion")
    deleted.comments.create!(user: reader, content: "Preserved comment")
    removed_comment = deleted.comments.create!(user: reader, content: "Removed comment")
    removed_comment.destroy!
    Jjaeks::Hide.new(deleted, actor: admin, public_reason: "other").call!
    deleted.destroy_or_tombstone!
    deleted.update_column(:content, "Residual deleted text")

    source.comments.create!(user: reader, content: "Comment on someone else's deleted post")
    source.destroy_or_tombstone!
    reader.jjaeks.create!(content: "Deleted post with no comments").destroy_or_tombstone!
    sign_in reader

    get account_content_history_path, params: { status: "hidden" }
    expect(history_ids).to be_empty
    get account_content_history_path, params: { status: "deleted", content: "comments" }
    expect(history_ids).to be_empty

    origin = account_content_history_path(status: "deleted")
    get origin
    expect(history_ids).to eq([ history_id(deleted) ])
    row = document.at_css("##{history_id(deleted)}")
    expect(row.text).to include(I18n.t("content_statuses.deleted"))
    expect(row.text).not_to include(deleted.content, removed_comment.content)
    expect(row.at_css("[data-field='metadata']")).to be_nil
    expect_history_cards_to_match_rows
    get row.at_css("a")["href"]
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(deleted.content)
    expect(document.at_css("a[data-jjaek-back]")["href"]).to eq(origin)

    get account_content_history_path, params: { status: "deleted", q: deleted.content }
    expect(history_ids).to be_empty
  end

  it "uses the same content badge as the admin inventory" do
    quote = reader.jjaeks.create!(quoted_jjaek: source, content: "Quote in both lists")
    sign_in reader
    get account_content_history_path
    personal_badge = document.at_css("##{history_id(quote)} [data-activity-kind='requote']")
    expect(personal_badge).to be_present
    expect(document.at_css("##{history_id(quote)} a[href^='/admin']")).to be_nil

    sign_in admin
    get content_admin_user_path(reader)
    expect(response).to have_http_status(:ok)
    admin_badge = document.at_css("#timeline_jjaek_#{quote.id} [data-activity-kind='requote']")
    expect(admin_badge).to be_present
    expect(admin_badge["class"]).to eq(personal_badge["class"])
    expect(admin_badge.text.strip).to eq(personal_badge.text.strip)
  end
end
