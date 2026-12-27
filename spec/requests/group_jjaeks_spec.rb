require "rails_helper"

RSpec.describe "Group Jjaeks", type: :request do
  let!(:group_admin) { User.create!(name: "Group admin", email: "group-jjaeks-group_admin@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:member) { User.create!(name: "Member", email: "group-jjaeks-member@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:pending_user) { User.create!(name: "Pending", email: "group-jjaeks-pending@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:non_member) { User.create!(name: "Non-member", email: "group-jjaeks-non-member@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "Group Book", authors_text: "Author") }

  it "explains the public or members-only audience for each Group type" do
    sign_in group_admin
    { public_group: "public", approval_group: "members", private_group: "members" }.each do |type, audience|
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Audience #{type}", group_type: type)
      get group_path(group)
      expect(response).to have_http_status(:ok)
      composer = Nokogiri::HTML(response.body).at_css("#jjaek-composer")
      expect(composer.at_css("p.text-sm.text-stone-600").text).to eq(I18n.t("jjaeks.form.group_sharing.#{audience}"))
      expect(composer.css("[name='jjaek[visibility]']")).to be_empty
    end
  end

  it "lets an active member create a group jjaek without a book" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    sign_in member

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "Group jjaek" } }
    }.to change(group.jjaeks, :count).by(1)

    expect(group.jjaeks.last.attributes).not_to have_key("book_id")
    expect(response).to redirect_to(group_path(group))
  end

  it "rerenders the group page with its members, form, and errors when a general jjaek is invalid" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Readers", group_type: :public_group, brand_color: "teal")
    group.group_memberships.create!(user: member, status: :active)
    existing_jjaek = group_admin.jjaeks.create!(group:, content: "Existing group jjaek")
    sign_in member

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "" } }, headers: { "Accept" => "text/html" }
    }.not_to change(Jjaek, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(group.name, existing_jjaek.content)
    expect(response.body).to include("data-member-preview", user_path(member))
    expect(response.body).to include(I18n.t("groups.active_member_count", count: 1))
    expect(response.body).to include(group_jjaeks_path(group), 'name="jjaek[content]"')
    page = Nokogiri::HTML(response.body)
    stripe = page.at_css("article#jjaek_#{existing_jjaek.id} [data-group-color]")
    expect(stripe["data-group-color"]).to eq("teal")
    expect(page.text).to include("내용을 입력해 주세요.")
    expect(page.text).not_to include("Content", "can't be blank")
    expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq("")
  end

  it "keeps private group content, members, and moderation display after overlong general input fails" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private readers", group_type: :private_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    moderated_member = User.create!(
      name: "Moderated member",
      email: "group-moderation-failure@example.com",
      password: "password123!"
    )
    group.group_memberships.create!(user: moderated_member, status: :active)
    group.group_memberships.create!(user: pending_user, status: :invited)
    source = group_admin.jjaeks.create!(group:, content: "GROUP_VISIBLE_SOURCE")
    create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "GROUP_VISIBLE_BOOK")
    member.jjaeks.create!(group:, quoted_jjaek: source, content: "GROUP_VISIBLE_REQUOTE")
    hidden = moderated_member.jjaeks.create!(group:, content: "GROUP_HIDDEN_BODY")
    Jjaeks::Hide.new(hidden, actor: group_admin, public_reason: "other").call!
    other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other group", group_type: :public_group)
    excluded = group_admin.jjaeks.create!(group: other_group, content: "GROUP_EXCLUDED_OTHER_GROUP")
    content = "GROUP_FAILED_INPUT_".ljust(201, "a")
    sign_in member

    get group_path(group)
    expect(response).to have_http_status(:ok)
    normal_page = Nokogiri::HTML(response.body)
    expect(normal_page.at_css("#jjaek-composer").text).to include(I18n.t("jjaeks.form.group_sharing.members"))
    expect(normal_page.text).to include(
      "GROUP_VISIBLE_SOURCE",
      "GROUP_VISIBLE_BOOK",
      "GROUP_VISIBLE_REQUOTE",
      I18n.t("jjaeks.moderation.reasons.other")
    )
    expect(normal_page.at_css("#jjaek_#{hidden.id}")).to be_present
    expect(normal_page.text).not_to include(hidden.content)
    requote_link = %(a[href="#{jjaek_requotes_path(source, return_to: group_path(group))}"])
    expect(normal_page.at_css(requote_link).text.strip).to eq(I18n.t("jjaeks.meta.requotes", count: 1))

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: } }, headers: { "Accept" => "text/html" }
    }.not_to change(Jjaek, :count)

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    actual_article_texts = page.css("article").map { |article| article.text.squish }
    expected_article_texts = normal_page.css("article").map { |article| article.text.squish }
    expect(actual_article_texts).to eq(expected_article_texts)
    expect(page.at_css(requote_link).text).to eq(normal_page.at_css(requote_link).text)
    expect(normal_page.css("[data-member-preview] a").map { |link| link["href"] }).to eq([ user_path(member), user_path(moderated_member) ])
    expect(page.css("[data-member-preview] a").map { |link| link["href"] }).to eq(normal_page.css("[data-member-preview] a").map { |link| link["href"] })
    expect(page.text).to include(I18n.t("groups.active_member_count", count: 2))
    expect(page.at_css(%(form[action="#{group_group_membership_path(group, membership)}"]))).to be_present
    expect(page.at_css(%(form[action="#{group_jjaeks_path(group)}"]))).to be_present
    expect(response.body).not_to include(excluded.content, hidden.content, pending_user.name)
    expect(page.at_css('[name="jjaek[visibility]"]')).to be_nil
    expect(page.at_css("#jjaek-composer").text).to include(I18n.t("jjaeks.form.group_sharing.members"))
    expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq(content)
    expect(page.text).to include("내용은 200자 이하로 입력해 주세요.")
  end

  it "preserves overlong group book content with a Korean validation error" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    member.bookshelf_entries.create!(book:)
    content = "동아리 책짹 입력 ".ljust(201, "a")
    sign_in member

    expect {
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: } }, headers: { "Accept" => "text/html" }
    }.not_to change(Jjaek, :count)

    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.text).to include("내용은 200자 이하로 입력해 주세요.")
    expect(page.text).not_to include("Content", "is too long")
    expect(page.at_css('textarea[name="jjaek[content]"]').text.delete_prefix("\n")).to eq(content)
    expect(page.at_css("form[action='#{group_jjaeks_path(group)}']")).to be_present
  end

  it "does not create a Jjaek while the group is pending or inactive" do
    group = Group.create!(group_admin: group_admin, name: "Lifecycle", group_type: :public_group, application_purpose: "Read together")
    sign_in group_admin

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "Pending" } }
    }.not_to change(Jjaek, :count)

    group.active!
    group.update!(
      lifecycle_status: :inactive,
      closure_reason: "Test closure",
      closed_at: Time.current
    )
    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "Inactive" } }
    }.not_to change(Jjaek, :count)
  end

  it "lets an active member create a group book jjaek for a shelved book" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    member.bookshelf_entries.create!(book: book)
    sign_in member

    expect {
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "Group book jjaek" } }
    }.to change(group.jjaeks, :count).by(1)

    expect(group.jjaeks.last.attached_books).to eq([ book ])
  end

  it "does not let an activity-suspended member create either kind of group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Moderated", group_type: :private_group)
    membership = group.group_memberships.create!(user: member, status: :active, moderation_status: :activity_suspended)
    existing = group_admin.jjaeks.create!(group:, content: "Still readable")
    member.bookshelf_entries.create!(book: book)
    sign_in member

    get group_path(group)
    expect(response.body).to include(existing.content)
    expect(membership).to be_active

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "Blocked" } }
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "Blocked book" } }
    }.not_to change(Jjaek, :count)
  end

  it "blocks update but allows deletion of an activity-suspended member's group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Moderated edits", group_type: :private_group)
    group.group_memberships.create!(user: member, status: :active, moderation_status: :activity_suspended)
    jjaek = member.jjaeks.create!(group:, content: "Before")
    sign_in member

    patch jjaek_path(jjaek), params: { jjaek: { edit_version: jjaek.edit_version, content: "Blocked update" } }
    expect(jjaek.reload.content).to eq("Before")

    expect { delete jjaek_path(jjaek) }.to change(Jjaek, :count).by(-1)
  end

  it "blocks both kinds of new Jjaek and editing during group operation suspension but preserves read and deletion" do
    admin = User.create!(name: "Global admin", email: "group-operation-jjaek-admin@example.com", password: "password123!", global_admin: true)
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Operation suspended", group_type: :private_group)
    group.group_memberships.create!(user: member, status: :active)
    member.bookshelf_entries.create!(book:)
    existing = member.jjaeks.create!(group:, content: "Preserved")
    Groups::SuspendOperation.new(group, actor: admin, public_reason: "other").call!
    sign_in member

    get jjaek_path(existing)
    expect(response).to have_http_status(:ok)
    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "Blocked" } }
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "Blocked book" } }
    }.not_to change(Jjaek, :count)
    patch jjaek_path(existing), params: { jjaek: { edit_version: existing.edit_version, content: "Blocked edit" } }
    expect(existing.reload.content).to eq("Preserved")
    expect { delete jjaek_path(existing) }.to change(Jjaek, :count).by(-1)
  end

  it "shows platform-hidden group jjaeks to readable members while exposing the original only to the author" do
    admin = User.create!(name: "Global admin", email: "hidden-group-jjaek-admin@example.com", password: "password123!", global_admin: true)
    other_member = User.create!(name: "Other member", email: "hidden-group-jjaek-other@example.com", password: "password123!")
    groups = [ false, true ].map do |suspended|
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Hidden group #{suspended}", group_type: :private_group)
      group.group_memberships.create!(user: member, status: :active)
      group.group_memberships.create!(user: other_member, status: :active)
      jjaek = member.jjaeks.create!(group:, content: "HIDDEN_GROUP_BODY_#{suspended}")
      Jjaeks::Hide.new(jjaek, actor: admin, public_reason: "other").call!
      Groups::SuspendOperation.new(group, actor: admin, public_reason: "other").call! if suspended
      [ group, jjaek ]
    end

    sign_in member
    groups.each do |group, jjaek|
      get group_path(group)
      expect(response.body).to include(
        "시스템 관리자에 의해 숨겨진 짹입니다.",
        "기타",
        jjaek.content
      )
    end

    sign_in other_member
    groups.each do |group, jjaek|
      get group_path(group)
      expect(response.body).to include(
        "시스템 관리자에 의해 숨겨진 짹입니다.",
        "기타"
      )
      expect(response.body).not_to include(jjaek.content)
    end
  end

  it "attaches an unshelved book to a group jjaek without registering it in the shelf" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    sign_in member

    expect {
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "No shelf" } }
    }.to change(group.jjaeks, :count).by(1).and change(BookshelfEntry, :count).by(0).and change(BookActivity, :count).by(0)

    expect(response).to redirect_to(group_path(group))
    expect(group.jjaeks.last.attached_books).to eq([ book ])
  end

  it "does not let a non-member create either kind of group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    non_member.bookshelf_entries.create!(book: book)
    sign_in non_member

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "General" } }
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "Book" } }
    }.not_to change(Jjaek, :count)
  end

  it "does not let a pending user create either kind of group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    group.group_memberships.create!(user: pending_user, status: :pending)
    pending_user.bookshelf_entries.create!(book: book)
    sign_in pending_user

    expect {
      post group_jjaeks_path(group), params: { jjaek: { content: "General" } }
      post group_jjaeks_path(group), params: { selected_books: [ book.id ], jjaek: { content: "Book" } }
    }.not_to change(Jjaek, :count)
  end

  it "uses the nested route group instead of a body group_id" do
    route_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Route group", group_type: :public_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Other group", group_type: :public_group)
    sign_in group_admin

    post group_jjaeks_path(route_group), params: { jjaek: { group_id: other_group.id, content: "Scoped" } }

    expect(Jjaek.last.group).to eq(route_group)
  end

  it "does not treat a group_id on the regular endpoint as group context" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Group", group_type: :public_group)
    sign_in group_admin

    post jjaeks_path, params: { group_id: group.id, jjaek: { content: "Regular endpoint" } }

    expect(Jjaek.last.group_id).to be_nil
  end

  it "allows a non-member to view both kinds in a public group" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    general = group_admin.jjaeks.create!(group:, content: "Public general")
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Public book")
    sign_in non_member

    get jjaek_path(general)
    expect(response).to have_http_status(:ok)
    get jjaek_path(book_jjaek)
    expect(response).to have_http_status(:ok)
  end

  it "blocks public post and comment access after a ban while preserving the records" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Banned public", group_type: :public_group)
    membership = group.group_memberships.create!(user: non_member, status: :active)
    general = non_member.jjaeks.create!(group:, content: "Preserved public content")
    comment = general.comments.create!(user: non_member, content: "Preserved comment")
    like = general.likes.create!(user: non_member)

    GroupMemberBans::Ban.new(membership, actor: group_admin, public_reason: "Rule").call!
    sign_in non_member
    get jjaek_path(general)

    expect(response).to have_http_status(:not_found)

    sign_in non_member
    get jjaek_comments_path(general)
    expect(response).to have_http_status(:not_found)
    expect(Jjaek.exists?(general.id)).to be(true)
    expect(Comment.exists?(comment.id)).to be(true)
    expect(Like.exists?(like.id)).to be(true)
  end

  it "keeps the feed, post, comments and book detail readable only by current members during restricted operation" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Members only during pauses")
    group.group_memberships.create!(user: member, status: :active)
    post_record = create_jjaek_with_books(books: [ book ], user: group_admin, group:, content: "PRESERVED MEMBER POST")
    comment = post_record.comments.create!(user: group_admin, content: "PRESERVED MEMBER COMMENT")

    group.update!(operation_suspended_at: Time.current)
    sign_in non_member
    get group_path(group)
    expect(response.body).not_to include(post_record.content)
    get jjaek_path(post_record)
    expect(response).to have_http_status(:not_found)
    get book_path(book, group_id: group.id)
    expect(response).to redirect_to(root_path)

    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current, operation_suspended_at: nil)
    group.pending_approval!
    sign_in member
    get group_path(group)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(post_record.content)
    get jjaek_path(post_record)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content)
    get book_path(book, group_id: group.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(post_record.content)

    sign_in non_member
    get jjaek_comments_path(post_record)
    expect(response).to have_http_status(:not_found)
  end

  it "removes approval content access after a ban" do
    approval_group = Group.create!(
    lifecycle_status: :active,
    group_admin: group_admin,
    name: "Banned approval",
    group_type: :approval_group
    )
    approval_membership = approval_group.group_memberships.create!(
    user: member,
    status: :active
    )
    approval_jjaek = group_admin.jjaeks.create!(
    group: approval_group,
    content: "Approval restricted"
    )

    GroupMemberBans::Ban.new(
    approval_membership,
    actor: group_admin,
    public_reason: "Rule"
    ).call!

    sign_in member

    get jjaek_path(approval_jjaek)

    expect(response).to have_http_status(:not_found)
    end

  it "removes private content access after a ban" do
    private_group = Group.create!(
    lifecycle_status: :active,
    group_admin: group_admin,
    name: "Banned private",
    group_type: :private_group
    )
    private_membership = private_group.group_memberships.create!(
    user: member,
    status: :active
    )
    private_jjaek = group_admin.jjaeks.create!(
    group: private_group,
    content: "Private restricted"
    )

    GroupMemberBans::Ban.new(
    private_membership,
    actor: group_admin,
    public_reason: "Rule"
    ).call!

    sign_in member

    get jjaek_path(private_jjaek)

    expect(response).to have_http_status(:not_found)
  end


  it "denies direct access to a group jjaek for an approval group non-member" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    general = group_admin.jjaeks.create!(group:, content: "Approval general")
    sign_in non_member

    get jjaek_path(general)
    expect(response).to have_http_status(:not_found)
  end

  it "denies direct access to a group book jjaek for an approval group non-member" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Approval book")
    sign_in non_member

    get jjaek_path(book_jjaek)

    expect(response).to have_http_status(:not_found)
  end

  it "denies direct access to a group jjaek for a private group non-member" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    general = group_admin.jjaeks.create!(group:, content: "Private general")
    sign_in non_member

    get jjaek_path(general)

    expect(response).to have_http_status(:not_found)
  end

  it "denies direct access to a group book jjaek for a private group non-member" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Private book")
    sign_in non_member

    get jjaek_path(book_jjaek)

    expect(response).to have_http_status(:not_found)
  end

  it "allows active members to access approval and private group jjaeks directly" do
    approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    approval_group.group_memberships.create!(user: member, status: :active)
    private_group.group_memberships.create!(user: member, status: :active)
    approval_jjaek = group_admin.jjaeks.create!(group: approval_group, content: "Approval member content")
    private_jjaek = group_admin.jjaeks.create!(group: private_group, content: "Private member content")
    sign_in member

    get jjaek_path(approval_jjaek)
    expect(response).to have_http_status(:ok)
    get jjaek_path(private_jjaek)
    expect(response).to have_http_status(:ok)
  end

  it "shows edit and delete actions to an active author in the existing header action area" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Group jjaek")
    sign_in member

    get group_path(group)

    header = Nokogiri::HTML(response.body).at_css("article#jjaek_#{jjaek.id} > div > div:first-child")
    expect(header.to_html).to include(edit_jjaek_path(jjaek), jjaek_path(jjaek))
    expect(header.text).to match(/수정.*삭제/m)
  end

  it "does not show edit or delete actions for another user's group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Member jjaek")
    sign_in group_admin

    get group_path(group)

    expect(response.body).not_to include(edit_jjaek_path(jjaek))
    expect(response.body).not_to include(%(action="#{jjaek_path(jjaek)}"))
  end

  it "edits Group content and attachments without showing visibility or changing context" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Other", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Before", visibility: :public_jjaek)
    quoted_jjaek = group_admin.jjaeks.create!(content: "Quoted")
    sign_in member

    get edit_jjaek_path(jjaek)

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("#jjaek-composer")["data-group-id"]).to eq(group.id.to_s)
    expect(response.body).to include(I18n.t("jjaeks.form.group_sharing.public"))
    expect(response.body).not_to include(I18n.t("jjaeks.form.selected_group", group_name: group.name))
    expect(response.body).not_to include(%(name="jjaek[visibility]"))

    patch jjaek_path(jjaek), params: {
      selected_books: [ book.id ],
      jjaek: {
        edit_version: jjaek.edit_version,
        content: "Changed",
        visibility: :private_jjaek,
        group_id: other_group.id,
        quoted_jjaek_id: quoted_jjaek.id,
        target_user_id: non_member.id
      }
    }

    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(jjaek.reload.content).to eq("Changed")
    expect(jjaek.visibility).to eq("public_jjaek")
    expect(jjaek.group).to eq(group)
    expect(jjaek.attached_books).to eq([ book ])
    expect(jjaek.quoted_jjaek).to be_nil
    expect(jjaek.target_user).to be_nil
  end

  it "preserves omitted group attachments and replaces explicitly selected books" do
    other_book = Book.create!(title: "Other Book", authors_text: "Other Author")
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group:, content: "Before")
    sign_in member

    patch jjaek_path(jjaek), params: { jjaek: { edit_version: jjaek.edit_version, content: "After" } }

    expect(jjaek.reload.content).to eq("After")
    expect(jjaek.attached_books).to eq([ book ])

    patch jjaek_path(jjaek), params: { selected_books: [ other_book.id ], jjaek: { edit_version: jjaek.edit_version, content: "After" } }
    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(jjaek.reload.attached_books).to eq([ other_book ])
  end

  it "rerenders an invalid group edit with the entered content and no visibility field" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Before")
    sign_in member

    patch jjaek_path(jjaek), params: { selected_books: [ book.id ], jjaek: { edit_version: jjaek.edit_version, content: "" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(%(name="jjaek[content]"))
    expect(response.body).not_to include(%(name="jjaek[visibility]"))
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#jjaek-composer")["data-group-id"]).to eq(group.id.to_s)
    expect(page.at_css("#jjaek-composer").text).to include(I18n.t("jjaeks.form.group_sharing.public"))
    expect(page.at_css("#jjaek-attached-books input[value='#{book.id}']")).to be_present
    expect(jjaek.reload.content).to eq("Before")
    expect(jjaek.attached_books).to be_empty
  end

  it "returns not found when a former author tries to edit or update" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    jjaek = member.jjaeks.create!(group:, content: "Before")
    sign_in member

    get edit_jjaek_path(jjaek)
    expect(response).to have_http_status(:not_found)

    sign_in member
    patch jjaek_path(jjaek), params: { jjaek: { edit_version: jjaek.edit_version, content: "Former change" } }

    expect(response).to have_http_status(:not_found)
    expect(jjaek.reload.content).to eq("Before")
  end

  it "lets a former author delete an inaccessible old private-group jjaek and redirects safely" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    jjaek = member.jjaeks.create!(group:, content: "Former secret")
    sign_in member

    expect { delete jjaek_path(jjaek) }.to change(Jjaek, :count).by(-1)
    expect(response).to redirect_to(groups_path)
    expect(response.body).not_to include("Former secret")
  end

  it "tombstones a group book jjaek with comments and preserves its book and conversation" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group:, content: "Group discussion")
    comment = jjaek.comments.create!(user: group_admin, content: "Existing comment")
    sign_in member

    expect { delete jjaek_path(jjaek) }.not_to change(Jjaek, :count)

    expect(jjaek.reload).to be_deleted
    expect(jjaek.attached_books).to eq([ book ])
    expect(jjaek.comments).to contain_exactly(comment)
    expect(response).to redirect_to(group_path(group))
  end

  it "does not let the group_admin delete another member's group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Member jjaek")
    sign_in group_admin

    expect { delete jjaek_path(jjaek) }.not_to change(Jjaek, :count)
  end

  it "keeps group book jjaeks out of the general book timeline" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group_book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Group-only book jjaek")
    sign_in non_member

    get book_path(book)

    expect(response.body).not_to include(group_book_jjaek.content)
  end

  it "shows group jjaeks on the author profile only when the viewer can read the group" do
    public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    public_jjaek = group_admin.jjaeks.create!(group: public_group, content: "Profile public group jjaek")
    approval_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group: approval_group, content: "Profile approval group book jjaek")
    sign_in non_member

    get user_path(group_admin)

    expect(response.body).to include(public_jjaek.content)
    expect(response.body).not_to include(approval_jjaek.content)

    approval_group.group_memberships.create!(user: non_member, status: :active)
    get user_path(group_admin)

    expect(response.body).to include(public_jjaek.content, approval_jjaek.content)
  end

  it "renders member actions and both requote destinations on an active public group card" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    jjaek = group_admin.jjaeks.create!(group:, content: "Read only group jjaek")
    sign_in group_admin

    get group_path(group)

    card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{jjaek.id}")
    expect(card.at_css("a[href='#{edit_jjaek_path(jjaek, return_to: group_path(group))}']")).to be_present
    comments = card.at_css("#comment_action_jjaek_#{jjaek.id} a")
    expect(comments["href"]).to eq(jjaek_comments_path(jjaek, comments_context: :group))
    expect(comments["data-turbo-stream"]).to eq("true")
    expect(card.at_css("form[action='#{jjaek_like_path(jjaek)}'] button")).to be_present
    menu = card.at_css("details[data-controller='requote-menu']")
    expect(menu.css("a").map { |link| link["href"] }).to contain_exactly(
      new_jjaek_path(return_to: group_path(group), quoted_jjaek_id: jjaek.id),
      new_group_jjaek_path(group, return_to: group_path(group), quoted_jjaek_id: jjaek.id)
    )
  end

  it "shows the book search context only to an active member" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)

    sign_in member
    get book_search_path(group_id: group.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(group.name)

    sign_in non_member
    get book_search_path(group_id: group.id)
    expect(response).to redirect_to(root_path)
  end

  it "defaults a shelved book's posting location to the entering group" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    member.bookshelf_entries.create!(book: book)
    sign_in member

    get book_path(book, group_id: group.id)

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    composer = page.at_css("#book-jjaek-form #jjaek-composer")
    form = composer.at_css("#jjaek-publish-form")
    expect(form["action"]).to eq(group_jjaeks_path(group))
    expect(composer["data-group-id"]).to eq(group.id.to_s)
    expect(composer.text).not_to include(I18n.t("jjaeks.form.selected_group", group_name: group.name))
    expect(composer.at_css("button[type='submit'][form='#{form['id']}']").text).to eq(I18n.t("jjaeks.actions.publish_short"))
    expect(composer.at_css("input[name='selected_books[]'][value='#{book.id}']")["form"]).to eq(form["id"])
    expect(composer.css("[name='jjaek[visibility]'], [name='jjaek[group_id]'], [name='book_post_destination']")).to be_empty
  end

  it "keeps group context while adding a searched book to the shelf" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    sign_in member

    get book_path(book, group_id: group.id)

    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#jjaek-publish-form")["action"]).to eq(group_jjaeks_path(group))
    expect(page.at_css("#jjaek-composer")["data-group-id"]).to eq(group.id.to_s)
    shelf_form = page.at_css("#book-shelf-dialog form[action='#{bookshelf_entries_path}']")
    expect(shelf_form.at_css("input[name='group_id']")["value"]).to eq(group.id.to_s)
    expect(member.bookshelf_entries.exists?(book:)).to be(false)

    expect {
      post bookshelf_entries_path, params: { book_id: book.id, group_id: group.id }
    }.to change(BookshelfEntry, :count).by(1).and change(Jjaek, :count).by(0)

    expect(response).to redirect_to(book_path(book, group_id: group.id))
    expect(member.bookshelf_entries.exists?(book: book)).to be(true)
    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#jjaek-publish-form")["action"]).to eq(group_jjaeks_path(group))
    expect(page.at_css("#jjaek-composer")["data-group-id"]).to eq(group.id.to_s)
    expect(page.at_css("input[name='selected_books[]'][value='#{book.id}'][form='jjaek-publish-form']")).to be_present
  end
  it "separates the group's book list from the personal book list" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Context readers", group_type: :private_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Other readers", group_type: :private_group)
    group.group_memberships.create!(user: member, status: :active)
    member.bookshelf_entries.create!(book: book)
    personal = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, content: "PERSONAL_BOOK_CONTEXT")
    group_post = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group: group, content: "SELECTED_GROUP_BOOK_CONTEXT")
    other_post = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group: other_group, content: "OTHER_GROUP_BOOK_CONTEXT")
    sign_in member

    get book_path(book, group_id: group.id)
    expect(response.body).to include(group_post.content)
    expect(response.body).not_to include(personal.content, other_post.content)

    get book_path(book)
    expect(response.body).to include(personal.content)
    expect(response.body).not_to include(group_post.content, other_post.content)

    sign_in non_member
    get book_path(book, group_id: group.id)
    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include(group_post.content)
  end

  it "keeps the group publishing context after a personal bookshelf move" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Moving readers", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    entry = member.bookshelf_entries.create!(book: book)
    target = member.bookshelves.create!(name: "Personal destination", visibility: :private)
    sign_in member

    patch move_bookshelf_entry_path(entry), params: { expected_bookshelf_id: entry.bookshelf_id, bookshelf_id: target.id, return_to: "book", group_id: group.id }

    expect(response).to redirect_to(book_path(book, group_id: group.id))
    expect(entry.reload.bookshelf).to eq(target)
    follow_redirect!
    page = Nokogiri::HTML(response.body)
    composer = page.at_css("#jjaek-composer")
    expect(composer.text).not_to include(I18n.t("jjaeks.form.selected_group", group_name: group.name))
    expect(composer["data-group-id"]).to eq(group.id.to_s)
    expect(composer.at_css("#jjaek-publish-form")["action"]).to eq(group_jjaeks_path(group))
    expect(composer.css("[name='jjaek[visibility]'], [name='jjaek[group_id]']")).to be_empty
    expect(composer.at_css("input[name='selected_books[]'][value='#{book.id}'][form='jjaek-publish-form']")).to be_present
  end

  it "keeps the group context on the Turbo search card after adding to the personal library" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Search readers", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    sign_in member

    expect {
      post bookshelf_entries_path, params: { book_id: book.id, group_id: group.id, bookshelf_entry_source: "book_search" },
                                   headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookActivity, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    book_link = Nokogiri::HTML(response.body).css("a[href]").find do |link|
      URI.parse(link["href"]).path == book_path(book)
    end
    expect(book_link).to be_present
    link_params = Rack::Utils.parse_query(URI.parse(book_link["href"]).query)
    expect(link_params["group_id"]).to eq(group.id.to_s)
    entry = member.bookshelf_entries.find_by!(book: book)
    expect(BookActivity.last).to have_attributes(user: member, bookshelf_entry: entry, action: "added_to_shelf")
    expect(entry.bookshelf.user).to eq(member)
  end
end
