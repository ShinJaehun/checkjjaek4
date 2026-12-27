require "rails_helper"

RSpec.describe "Likes", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "reader2@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:author) { User.create!(name: "Author", email: "author2@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "좋아요 책", authors_text: "저자") }
  let!(:jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, content: "Public jjaek") }

  it "lets a signed-in user like an accessible jjaek" do
    sign_in user

    expect {
      post jjaek_like_path(jjaek)
    }.to change(Like, :count).by(1)
  end

  it "does not create a like when a group jjaek is hidden during the request" do
    moderator = User.create!(name: "Moderator", email: "like-race-admin@example.com", password: "password123!", global_admin: true)
    group = Group.create!(name: "Readers", group_admin: author, group_type: :public_group, lifecycle_status: :active)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = group.jjaeks.create!(user: author, content: "Group post")
    sign_in user
    allow_any_instance_of(LikesController).to receive(:set_jjaek).and_wrap_original do |original|
      original.call
      Jjaeks::Hide.new(Jjaek.find(group_jjaek.id), actor: moderator, public_reason: "other").call!
    end

    expect { post jjaek_like_path(group_jjaek) }.not_to change(Like, :count)

    expect(group_jjaek.reload).to be_hidden
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
  end

  it "keeps the html fallback redirect when liking a jjaek" do
    sign_in user

    post jjaek_like_path(jjaek)

    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq(I18n.t("likes.notices.created"))
  end

  it "replaces only the like summary action on turbo stream like" do
    sign_in user

    expect {
      post jjaek_like_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Like, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="like_action_jjaek_#{jjaek.id}"))
    expect(response.body).to include("좋아요 1개")
    expect(response.body).to include("좋아요 취소")
    document = Nokogiri::HTML(response.body)
    %w[like_action book_friend_like_action].each do |action|
      summary = document.at_css("turbo-stream[target='#{action}_jjaek_#{jjaek.id}']")
      expect(summary.css("button").size).to eq(1)
      button = summary.at_css("form[action='#{jjaek_like_path(jjaek)}'] button")
      expect(button["aria-label"]).to eq(I18n.t("likes.actions.like"))
      expect(button["aria-description"]).to eq(I18n.t("jjaeks.meta.likes", count: 1))
      expect(button["aria-pressed"]).to eq("true")
      expect(button.text.strip).to eq("1")
      expect(button.at_css("svg[aria-hidden='true']")["fill"]).to eq("currentColor")
      expect(button.parent.at_css("input[name='_method']")["value"]).to eq("delete")
    end
    expect(response.body).not_to include(jjaek.content)
  end

  it "redirects guests to sign in when liking a jjaek" do
    post jjaek_like_path(jjaek)

    expect(response).to redirect_to(new_user_session_path)
  end

  it "does not create a duplicate like for the same user and jjaek" do
    sign_in user
    jjaek.likes.create!(user:)

    expect {
      post jjaek_like_path(jjaek)
    }.not_to change(Like, :count)
  end

  it "redirects a stale like for a hard-deleted jjaek without side effects" do
    remaining_like = jjaek.likes.create!(user: author)
    stale_jjaek = author.jjaeks.create!(content: "Deleted before like")
    stale_jjaek_id = stale_jjaek.id
    stale_jjaek.destroy!
    sign_in user
    like_state = Like.order(:id).pluck(:id, :jjaek_id, :user_id, :updated_at)
    jjaek_state = Jjaek.order(:id).pluck(:id, :content, :updated_at)
    notification_count = Notification.count

    post jjaek_like_path(stale_jjaek_id), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
    expect(Like.order(:id).pluck(:id, :jjaek_id, :user_id, :updated_at)).to eq(like_state)
    expect(Jjaek.order(:id).pluck(:id, :content, :updated_at)).to eq(jjaek_state)
    expect(Notification.count).to eq(notification_count)
    expect(remaining_like.reload).to be_persisted
  end

  it "lets the user remove their like" do
    sign_in user
    jjaek.likes.create!(user:)

    expect {
      delete jjaek_like_path(jjaek)
    }.to change(Like, :count).by(-1)
  end

  it "redirects a stale unlike after the parent and its like were hard-deleted" do
    remaining_like = jjaek.likes.create!(user: author)
    stale_jjaek = author.jjaeks.create!(content: "Deleted before unlike")
    stale_like = stale_jjaek.likes.create!(user: user)
    stale_jjaek_id = stale_jjaek.id
    stale_jjaek.destroy!
    expect(Like.exists?(stale_like.id)).to be(false)
    sign_in user
    like_state = Like.order(:id).pluck(:id, :jjaek_id, :user_id, :updated_at)
    jjaek_state = Jjaek.order(:id).pluck(:id, :content, :updated_at)
    notification_count = Notification.count

    delete jjaek_like_path(stale_jjaek_id)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
    expect(Like.order(:id).pluck(:id, :jjaek_id, :user_id, :updated_at)).to eq(like_state)
    expect(Jjaek.order(:id).pluck(:id, :content, :updated_at)).to eq(jjaek_state)
    expect(Notification.count).to eq(notification_count)
    expect(remaining_like.reload).to be_persisted
  end

  it "lets the user remove their existing like from a tombstoned jjaek" do
    sign_in user
    jjaek.likes.create!(user:)
    jjaek.comments.create!(user: author, content: "Keeps shell")
    jjaek.destroy_or_tombstone!

    get jjaek_path(jjaek)
    expect(response.body).to include(I18n.t("likes.actions.unlike"))

    expect {
      delete jjaek_like_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Like, :count).by(-1)
    expect(response.body).to include(%(action="remove"))
    expect(response.body).to include(%(target="like_action_jjaek_#{jjaek.id}"))
  end

  it "keeps the html fallback redirect when unliking a jjaek" do
    sign_in user
    jjaek.likes.create!(user:)

    delete jjaek_like_path(jjaek)

    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq(I18n.t("likes.notices.destroyed"))
  end

  it "replaces only the like summary action on turbo stream unlike" do
    sign_in user
    jjaek.likes.create!(user:)

    expect {
      delete jjaek_like_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Like, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="like_action_jjaek_#{jjaek.id}"))
    expect(response.body).to include("좋아요 0개")
    preview = Nokogiri::HTML(response.body).at_css("turbo-stream[target='book_friend_like_action_jjaek_#{jjaek.id}']")
    button = preview.at_css("form[action='#{jjaek_like_path(jjaek)}'][method='post'] button")
    expect(button["aria-description"]).to eq(I18n.t("jjaeks.meta.likes", count: 0))
    expect(button["aria-pressed"]).to eq("false")
    expect(button.text.strip).to eq("0")
    expect(button.at_css("svg[aria-hidden='true']")["fill"]).to eq("none")
    expect(button.parent.at_css("input[name='_method']")).to be_nil
    expect(response.body).not_to include("좋아요 취소")
    expect(response.body).not_to include(jjaek.content)
  end

  it "redirects back with an alert when the like does not exist" do
    sign_in user

    delete jjaek_like_path(jjaek)

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq("좋아요를 찾을 수 없습니다.")
  end

  it "lets an active group member like and unlike general and book jjaeks" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    group_book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, group:, content: "Group book jjaek")
    sign_in user

    [ group_jjaek, group_book_jjaek ].each do |record|
      expect { post jjaek_like_path(record) }.to change(record.likes, :count).by(1)
      expect { delete jjaek_like_path(record) }.to change(record.likes, :count).by(-1)
    end
  end

  it "does not let a public group non-member create a like or see the like button" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Public", group_type: :public_group)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    group_jjaek.likes.create!(user: author)
    sign_in user

    expect { post jjaek_like_path(group_jjaek) }.not_to change(Like, :count)

    get jjaek_path(group_jjaek)
    document = Nokogiri::HTML(response.body)
    expect(response.body).to include(I18n.t("jjaeks.meta.likes", count: 1))
    expect(document.at_css(%(form[action="#{jjaek_like_path(group_jjaek)}"] button))).to be_nil
  end

  it "does not create a like for an inactive group or ended membership" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Public", group_type: :public_group)
    membership = group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    sign_in user

    membership.destroy!
    expect { post jjaek_like_path(group_jjaek) }.not_to change(Like, :count)

    group.group_memberships.create!(user:, status: :active)
    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    expect { post jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
  end

  it "blocks both like actions while activity-suspended" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Moderated likes", group_type: :private_group)
    membership = group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    group_jjaek.likes.create!(user:)
    membership.update!(moderation_status: :activity_suspended)
    sign_in user

    post jjaek_like_path(group_jjaek)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
  end

  it "keeps a visible own like after group closure" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    sign_in user

    group_jjaek.likes.create!(user:)
    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
  end

  it "blocks both like actions on a tombstoned group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    group_jjaek.likes.create!(user:)
    group_jjaek.comments.create!(user: author, content: "Keeps shell")
    group_jjaek.destroy_or_tombstone!
    sign_in user

    expect { post jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
  end

  it "does not remove another user's group like" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    other_like = group_jjaek.likes.create!(user: author)
    sign_in user

    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
    expect(other_like.reload).to be_persisted
  end

  it "does not remove an existing like after membership ends and group content access is lost" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    like = group_jjaek.likes.create!(user:)
    membership.destroy!
    sign_in user

    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(flash[:alert]).not_to eq(I18n.t("jjaeks.alerts.not_found_or_inaccessible"))
    expect(group_jjaek.reload).to be_persisted
    expect(like.reload).to be_persisted
  end

  it "blocks unlike on a hidden group jjaek even after regaining read access" do
    admin = User.create!(
      name: "Moderator",
      email: "hidden-like-moderator@example.com",
      password: "password123!",
      global_admin: true
    )
    group = Group.create!(
      lifecycle_status: :active,
      group_admin: author,
      name: "Hidden approval",
      group_type: :approval_group
    )
    membership = group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Hidden group jjaek")
    like = group_jjaek.likes.create!(user:)
    Jjaeks::Hide.new(group_jjaek, actor: admin, public_reason: "other").call!
    membership.destroy!
    sign_in user

    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
    expect(response).to redirect_to(root_path)
    expect(like.reload).to be_persisted

    group.group_memberships.create!(user:, status: :active)
    expect { delete jjaek_like_path(group_jjaek) }.not_to change(Like, :count)
  end

  %i[operation_suspended reactivation_pending departed banned].each do |restriction|
    it "denies both like requests when a public group is #{restriction}" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Public readers")
      membership = group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Group post with an existing like")
      like = group_jjaek.likes.create!(user:)
      unliked_jjaek = author.jjaeks.create!(group:, content: "Group post without a like")

      case restriction
      when :operation_suspended
        group.update!(operation_suspended_at: Time.current)
      when :reactivation_pending
        group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
        group.update!(lifecycle_status: :pending_approval)
      when :departed
        membership.destroy!
      when :banned
        GroupMemberBans::Ban.new(membership, actor: author, public_reason: "Repeated violations").call!
      end

      sign_in user
      expect { post jjaek_like_path(unliked_jjaek) }.not_to change(Like, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))

      expect {
        delete jjaek_like_path(group_jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.not_to change(Like, :count)
      expect(response).to redirect_to(root_path)
      expect(like.reload).to be_persisted

      next if restriction == :banned

      get jjaek_path(group_jjaek)
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{jjaek_like_path(group_jjaek)}"]))).to be_nil
    end
  end

  it "restores the like button after an active member turbo-unlikes a normal group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user:, status: :active)
    group_jjaek = author.jjaeks.create!(group:, content: "Group jjaek")
    group_jjaek.likes.create!(user:)
    sign_in user

    delete jjaek_like_path(group_jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    document = Nokogiri::HTML(response.body)
    expect(response.body).to include(%(action="replace"))
    like_button = document.at_css(%(form[action="#{jjaek_like_path(group_jjaek)}"] button))
    expect(like_button["aria-label"]).to eq(I18n.t("likes.actions.like"))
    expect(like_button["aria-pressed"]).to eq("false")
  end
end
