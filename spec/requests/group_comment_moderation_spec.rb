require "rails_helper"

RSpec.describe "Group Comment moderation", type: :request do
  let!(:group_admin) { User.create!(name: "Group admin", email: "group-comment-http@example.com", password: "password123!") }
  let!(:author) { User.create!(name: "Author", email: "group-comment-author-http@example.com", password: "password123!") }
  let!(:global_admin) { User.create!(name: "Global admin", email: "group-comment-global-http@example.com", password: "password123!", global_admin: true) }
  let!(:group) { Group.create!(lifecycle_status: :active, group_admin:, name: "Moderated comments", group_type: :private_group) }
  let!(:jjaek) { author.jjaeks.create!(group:, content: "Group parent") }
  let!(:comment) { jjaek.comments.create!(user: author, content: "Group comment") }

  before { sign_in group_admin }

  it "hides and restores another user's comment with group audit actions" do
    post jjaek_comment_group_hides_path(jjaek, comment), params: {
      moderation_action: { public_reason: "other", internal_note: "Group hide note" }
    }

    expect(response).to redirect_to(jjaek_path(jjaek, anchor: ActionView::RecordIdentifier.dom_id(comment)))
    expect(comment.reload).to be_hidden
    hide = comment.current_hide_action
    expect(hide).to have_attributes(actor: group_admin, moderation_authority: "group", internal_note: "Group hide note")

    post jjaek_comment_group_restorations_path(jjaek, comment), params: {
      expected_action_id: comment.current_hide_action&.id,
      moderation_action: { public_reason: "Resolved", internal_note: "Group restore note" }
    }

    expect(response).to redirect_to(jjaek_path(jjaek, anchor: ActionView::RecordIdentifier.dom_id(comment)))
    expect(comment.reload).not_to be_hidden
    expect(comment.moderation_actions.action_type_restore.sole).to have_attributes(
      actor: group_admin, moderation_authority: "group", reversal_of: hide,
      public_reason: "Resolved", internal_note: "Group restore note"
    )
  end

  it "keeps comment originals and actions independent from a platform-hidden parent in HTML and Turbo" do
    group.group_memberships.create!(user: author, status: :active)
    reply_author = User.create!(name: "Hidden reply writer", email: "hidden-group-reply@example.com", password: "password123!")
    group.group_memberships.create!(user: reply_author, status: :active)
    platform_reply = jjaek.comments.create!(user: reply_author, content: "PLATFORM ONLY REPLY")
    visible_reply = jjaek.comments.create!(user: author, content: "VISIBLE REPLY")
    Comments::Hide.new(comment, actor: group_admin, public_reason: "other", internal_note: "Group reply note").call!
    Comments::Hide.new(platform_reply, actor: global_admin, public_reason: "other", internal_note: "Platform reply note").call!
    Jjaeks::Hide.new(jjaek, actor: global_admin, public_reason: "other").call!

    get jjaek_path(jjaek)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(jjaek.content, platform_reply.content)
    get jjaek_comments_path(jjaek, comments_context: :group), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(comment.content, visible_reply.content, platform_reply.content, reply_author.name, "Group reply note", I18n.t("comments.moderation.hidden_by_platform"))
    expect(response.body).not_to include(jjaek.content, "Platform reply note", new_jjaek_comment_group_restoration_path(jjaek, platform_reply))

    get new_jjaek_comment_group_restoration_path(jjaek, comment)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content, "Group reply note", I18n.t("jjaeks.moderation.hidden_by_system_admin"))
    expect(response.body).to include(jjaek.content)
    expect(response.body).not_to include("Platform reply note")
    expect(Nokogiri::HTML(response.body).at_css("[data-comment-moderation-jjaek] img")).to be_present

    sign_in reply_author
    get jjaek_path(jjaek)
    expect(response.body).to include(platform_reply.content)
    expect(response.body).not_to include(jjaek.content, comment.content, "Platform reply note", "Group reply note")

    sign_in global_admin
    get jjaek_path(jjaek)
    expect(response.body).to include(jjaek.content, platform_reply.content, comment.content, "Platform reply note", "Group reply note")
  end

  it "rejects a comment edit that reaches the write lock after the comment was hidden" do
    group.group_memberships.create!(user: author, status: :active)
    sign_in author
    original_content = comment.content
    hide_triggered = false
    allow_any_instance_of(Group).to receive(:with_lock).and_wrap_original do |original, &write|
      unless hide_triggered
        hide_triggered = true
        Comments::Hide.new(Comment.find(comment.id), actor: group_admin, public_reason: "other").call!
      end
      original.call(&write)
    end

    patch jjaek_comment_path(jjaek, comment), params: { comment: { content: "Late edit" } }

    expect(response).to redirect_to(root_path)
    expect(comment.reload).to be_hidden
    expect(comment.content).to eq(original_content)
    expect(comment.current_hide_action).to be_group_authority
  end

  it "rejects own, personal, other Group, and current global admin comments" do
    own = jjaek.comments.create!(user: group_admin, content: "Own")
    personal_jjaek = author.jjaeks.create!(content: "Personal")
    personal = personal_jjaek.comments.create!(user: author, content: "Personal comment")
    other_group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Other", group_type: :private_group)
    other_jjaek = author.jjaeks.create!(group: other_group, content: "Other group")
    other = other_jjaek.comments.create!(user: author, content: "Other comment")
    admin_comment = jjaek.comments.create!(user: global_admin, content: "Global comment")

    [ [ jjaek, own ], [ personal_jjaek, personal ], [ other_jjaek, other ], [ jjaek, admin_comment ] ].each do |parent, target|
      expect {
        post jjaek_comment_group_hides_path(parent, target), params: { moderation_action: { public_reason: "other" } }
      }.not_to change(ModerationAction, :count)
      expect(target.reload).not_to be_hidden
    end

    Comments::Hide.new(own, actor: global_admin, public_reason: "other").call!
    expect {
      post jjaek_comment_group_restorations_path(jjaek, own), params: { expected_action_id: own.current_hide_action&.id, moderation_action: { public_reason: "Self restore" } }
    }.not_to change(ModerationAction, :count)
    expect(own.reload).to be_hidden
  end

  it "restores a historic group hide while administrator self-restore stays forbidden" do
    hide = Comments::Hide.new(comment, actor: group_admin, public_reason: "other").call!.current_hide_action
    comment.update_column(:user_id, global_admin.id)

    sign_in global_admin
    expect {
      post admin_jjaek_comment_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "Self restore" } }
    }.not_to change(ModerationAction, :count)
    expect(comment.reload).to be_hidden

    sign_in group_admin
    post jjaek_comment_group_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "Resolved" } }
    expect(comment.reload).not_to be_hidden
    expect(comment.moderation_actions.action_type_restore.sole).to have_attributes(moderation_authority: "group", reversal_of: hide)
    expect(hide.reload).to be_group_authority
  end

  it "rejects platform-origin restore and invalid reasons without changing state or audit" do
    expect {
      post jjaek_comment_group_hides_path(jjaek, comment), params: { moderation_action: { public_reason: "undefined" } }
    }.not_to change(ModerationAction, :count)
    expect(comment.reload).not_to be_hidden

    Comments::Hide.new(comment, actor: group_admin, public_reason: "other").call!
    expect {
      post jjaek_comment_group_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "" } }
    }.not_to change(ModerationAction, :count)
    expect(comment.reload).to be_hidden

    Comments::Restore.new(comment, expected_action_id: comment.current_hide_action&.id, actor: group_admin, public_reason: "Resolved").call!
    Comments::Hide.new(comment, actor: global_admin, public_reason: "other").call!
    expect {
      post jjaek_comment_group_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "Blocked" } }
    }.not_to change(ModerationAction, :count)
    expect(comment.reload).to be_hidden
  end

  it "blocks both new hides and restorations in an inactive group" do
    hidden_before_closure = jjaek.comments.create!(user: author, content: "Hidden before closure")
    new_target = jjaek.comments.create!(user: author, content: "New inactive target")
    Comments::Hide.new(hidden_before_closure, actor: group_admin, public_reason: "other").call!
    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)

    expect {
      post jjaek_comment_group_hides_path(jjaek, new_target), params: { moderation_action: { public_reason: "other" } }
    }.not_to change(ModerationAction, :count)
    expect(new_target.reload).not_to be_hidden

    expect {
      post jjaek_comment_group_restorations_path(jjaek, hidden_before_closure), params: {
        expected_action_id: hidden_before_closure.current_hide_action&.id,
        moderation_action: { public_reason: "Resolved" }
      }
    }.not_to change(ModerationAction, :count)
    expect(hidden_before_closure.reload).to be_hidden
  end

  it "rejects pending and operation-suspended Groups" do
    pending_group = Group.create!(group_admin:, name: "Pending", group_type: :private_group, application_purpose: "Pending")
    suspended_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended", group_type: :private_group, operation_suspended_at: Time.current)

    [ pending_group, suspended_group ].each do |target_group|
      parent = author.jjaeks.create!(group: target_group, content: "Restricted parent")
      target = parent.comments.create!(user: author, content: "Restricted comment")
      expect {
        post jjaek_comment_group_hides_path(parent, target), params: { moderation_action: { public_reason: "other" } }
      }.not_to change(ModerationAction, :count)
      expect(target.reload).not_to be_hidden

      target.update!(hidden_at: Time.current)
      ModerationAction.create!(target:, actor: group_admin, action_type: :hide, public_reason: "other", moderation_authority: "group")
      expect {
        post jjaek_comment_group_restorations_path(parent, target), params: { expected_action_id: target.current_hide_action&.id, moderation_action: { public_reason: "Blocked" } }
      }.not_to change(ModerationAction, :count)
      expect(target.reload).to be_hidden
    end
  end

  it "moves moderation authority to the current Group admin" do
    new_admin = User.create!(name: "New admin", email: "new-group-comment-http@example.com", password: "password123!")
    group.group_memberships.create!(user: new_admin, status: :active)
    hide = Comments::Hide.new(comment, actor: group_admin, public_reason: "other").call!.current_hide_action
    group.transfer_admin_to!(new_admin, by: group_admin)

    expect {
      post jjaek_comment_group_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "Blocked" } }
    }.not_to change(ModerationAction, :count)
    expect(comment.reload).to be_hidden

    sign_in new_admin
    post jjaek_comment_group_restorations_path(jjaek, comment), params: { expected_action_id: comment.current_hide_action&.id, moderation_action: { public_reason: "Resolved" } }
    expect(comment.reload).not_to be_hidden
    expect(comment.moderation_actions.action_type_restore.sole).to have_attributes(actor: new_admin, moderation_authority: "group", reversal_of: hide)
  end

  it "treats a comment ID from another parent as stale on hide without changing state" do
    other_jjaek = author.jjaeks.create!(group:, content: "Other parent")
    other_comment = other_jjaek.comments.create!(user: author, content: "Other comment")
    notification_count = Notification.count
    comment_count = Comment.count

    expect {
      post jjaek_comment_group_hides_path(jjaek, other_comment), params: { moderation_action: { public_reason: "other" } }
    }.not_to change(ModerationAction, :count)
    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.moderation.alerts.stale_action"))
    expect(Notification.count).to eq(notification_count)
    expect(Comment.count).to eq(comment_count)
    expect(other_comment.reload).not_to be_hidden
  end

  it "treats a comment ID from another parent as stale on restore without changing state" do
    other_jjaek = author.jjaeks.create!(group:, content: "Other parent")
    other_comment = other_jjaek.comments.create!(user: author, content: "Other comment")
    Comments::Hide.new(other_comment, actor: group_admin, public_reason: "other").call!
    notification_count = Notification.count
    comment_count = Comment.count

    expect {
      post jjaek_comment_group_restorations_path(jjaek, other_comment), params: { expected_action_id: other_comment.current_hide_action&.id, moderation_action: { public_reason: "Resolved" } }
    }.not_to change(ModerationAction, :count)
    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.moderation.alerts.stale_action"))
    expect(Notification.count).to eq(notification_count)
    expect(Comment.count).to eq(comment_count)
    expect(other_comment.reload).to be_hidden
  end
end
