require "rails_helper"

RSpec.describe "Notifications", type: :request do
  let!(:recipient) { User.create!(name: "Recipient", email: "recipient-notifications@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:actor) { User.create!(name: "Actor", email: "actor-notifications@example.com", password: "password123!", password_confirmation: "password123!") }

  def parse_html
    Nokogiri::HTML.parse(response.body)
  end

  it "keeps repeated association queries bounded for mixed notifications about the same post and group" do
    group = Group.create!(group_admin: actor, name: "Shared circle", group_type: :private_group, lifecycle_status: :active)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    source = recipient.jjaeks.create!(content: "Original")
    quote = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "Group quote")
    Notification.create!(recipient:, actor:, action: :requote_created, notifiable: quote, read_at: Time.current)
    sign_in recipient

    observations = []
    3.times do |index|
      comment = quote.comments.create!(user: actor, content: "Reply #{index}")
      moderated_comment = quote.comments.create!(user: recipient, content: "Moderated reply #{index}")
      event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :approved)
      action = ModerationAction.create!(target: membership, actor:, action_type: :suspend_activity,
                                        public_reason: "Rule #{index}", internal_note: "PRIVATE_NOTE")
      hide = ModerationAction.create!(target: moderated_comment, actor:, action_type: :hide,
                                      public_reason: "other", moderation_authority: "platform")
      { comment_created: comment, group_membership_approved: event, group_member_activity_suspended: action,
        comment_hidden: hide }.each do |type, notifiable|
        Notification.create!(recipient:, actor:, action: type, notifiable:, read_at: Time.current)
      end
      next if index == 1

      get notifications_path # Warm schema metadata before observing SQL.
      queries = { executed: 0, cached: 0 }
      subscriber = ->(*args) do
        payload = args.last
        next if payload[:name].in?(%w[SCHEMA TRANSACTION]) || !payload[:sql].match?(/\A\s*SELECT\b/i)

        queries[payload[:cached] ? :cached : :executed] += 1
      end
      ActiveRecord::Base.uncached do
        ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
          get notifications_path
        end
      end
      observations << queries
      articles = parse_html.css("article")
      expect(articles.size).to eq(1 + 4 * (index + 1))
      expect(articles.css("a").map { |link| link["href"] }).to include(jjaek_path(quote, return_to: notifications_path), group_path(group))
      expect(articles.map(&:text).join).to include(group.name, I18n.t("notifications.messages.group_comment_created_html", actor_name: actor.name, group_name: group.name))
      avatars = articles.css("img").reject { |img| img["src"].include?("system_admin_128") }
      expect(avatars.map { |img| img["alt"] }).to all(eq(actor.name))
      expect(avatars.size).to eq(index + 2)
      expect(articles.css("img[src*='system_admin_128']").size).to eq(index + 1)
      expect(response.body).not_to include("PRIVATE_NOTE", source.content, quote.content)
    end

    expect(observations.first[:executed]).to be_positive
    expect(observations.last).to eq(observations.first)
  end

  it "keeps show permission separate from a false interaction permission for the same hidden post" do
    actor.update_column(:global_admin, true)
    post = recipient.jjaeks.create!(content: "Hidden original")
    comment = post.comments.create!(user: actor, content: "Hidden context comment")
    Notification.create!(recipient:, actor:, action: :comment_created, notifiable: comment)
    post.update!(hidden_at: Time.current)
    action = ModerationAction.create!(target: post, actor:, action_type: :hide, public_reason: "other", moderation_authority: "platform")
    Notification.create!(recipient:, actor:, action: :jjaek_hidden, notifiable: action)
    sign_in recipient

    get notifications_path

    articles = parse_html.css("article")
    unavailable = articles.find { |article| article.text.include?(I18n.t("notifications.messages.comment_unavailable")) }
    expect(unavailable.at_css("a")["href"]).to eq(root_path)
    expect(unavailable.at_css("img")).to be_nil
    expect(unavailable.at_css("[data-notification-identity]")).to be_nil
    expect(articles.css("a").map { |link| link["href"] }).to include(jjaek_path(post, return_to: notifications_path))
    expect(response.body).not_to include(post.content, comment.content)
  end

  it "uses the operator identity for prior public posts, comments and activity notifications" do
    previous_post = actor.jjaeks.create!(content: "Previous public post")
    discussion = recipient.jjaeks.create!(content: "Public discussion")
    comment = discussion.comments.create!(user: actor, content: "Previous reply")
    Notification.create!(recipient:, actor:, action: :comment_created, notifiable: comment)
    actor.update_column(:global_admin, true)
    sign_in recipient

    operator_name = "책짹 운영자"
    get jjaek_path(previous_post)
    card = parse_html.at_css("#jjaek_#{previous_post.id}")
    expect(card.at_css("a[href='#{user_path(actor)}']").text).to eq(operator_name)
    expect(card.at_css(%(img[alt="#{operator_name}"]))["src"]).to include("system_admin_128")
    expect(card.to_html).not_to include(actor.name)

    get jjaek_path(discussion)
    card = parse_html.at_css("#comment_#{comment.id}")
    expect(card.text).to include(operator_name, comment.content)
    expect(card.at_css(%(img[alt="#{operator_name}"]))["src"]).to include("system_admin_128")
    expect(card.to_html).not_to include(actor.name)

    get notifications_path
    item = parse_html.at_css("article a[href='#{jjaek_path(discussion, return_to: notifications_path)}']")
    expect(item.text).to include(I18n.t("notifications.messages.comment_created_html", actor_name: operator_name))
    expect(item.at_css(%(img[alt="#{operator_name}"]))["src"]).to include("system_admin_128")
    expect(item.to_html).not_to include(actor.name)
  end

  it "shows an unread badge for a notification arriving after the inbox is marked as read" do
    post = actor.jjaeks.create!(target_user: recipient, content: "First notification")
    existing = Notification.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: post)
    arriving_post = actor.jjaeks.create!(target_user: recipient, content: "Arriving notification")
    other = Notification.create!(recipient: actor, actor: recipient, action: :profile_jjaek_created, notifiable: arriving_post)
    arriving = nil
    sign_in recipient
    allow_any_instance_of(NotificationsController).to receive(:mark_notifications_as_read).and_wrap_original do |original, *args|
      original.call(*args)
      arriving = Notification.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: arriving_post)
    end

    get notifications_path

    expect(existing.reload.read_at).to be_present
    expect(arriving.reload.read_at).to be_nil
    expect(parse_html.at_css("#notification-badge").text.strip).to eq("1")
    expect(other.reload.read_at).to be_nil
    expect(parse_html.css("article").size).to eq(1)
    expect(parse_html.at_css("article")["class"]).not_to include("opacity-60")
  end

  it "keeps notifications received after the unread snapshot unread" do
    first_post = actor.jjaeks.create!(target_user: recipient, content: "Existing notification")
    existing = Notification.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: first_post)
    later_post = actor.jjaeks.create!(target_user: recipient, content: "Later notification")
    late = nil
    sign_in recipient
    allow_any_instance_of(NotificationsController).to receive(:mark_notifications_as_read).and_wrap_original do |original, *args|
      late = Notification.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: later_post)
      original.call(*args)
    end

    get notifications_path

    expect(existing.reload.read_at).to be_present
    expect(late.reload.read_at).to be_nil
  end

  it "redirects guests to sign in" do
    get notifications_path

    expect(response).to redirect_to(new_user_session_path)
  end

  it "shows the unread notification count in the navigation" do
    actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends).tap do |jjaek|
      Notification.notify_profile_jjaek_created(jjaek)
    end
    sign_in recipient

    get root_path

    container = parse_html.at_css("#notification-badge-container")
    badge = container.at_css("#notification-badge")
    expect(container).not_to be_nil
    expect(badge).not_to be_nil
    expect(badge.text.strip).to eq("1")
  end

  it "renders the notification badge container when there are no unread notifications" do
    sign_in recipient

    get root_path

    container = parse_html.at_css("#notification-badge-container")
    expect(container).not_to be_nil
    expect(container.at_css("#notification-badge")).to be_nil
  end

  it "disables Turbo prefetch on the notification link" do
    sign_in recipient

    get root_path

    notification_link = parse_html.at_css("a[href='#{notifications_path}']")
    expect(notification_link).not_to be_nil
    expect(notification_link["data-turbo-prefetch"]).to eq("false")
  end

  it "disables Turbo prefetch when returning from a jjaek to notifications" do
    post = actor.jjaeks.create!(target_user: recipient, content: "Notification post")
    sign_in recipient

    get jjaek_path(post, return_to: notifications_path)

    back_link = parse_html.at_css("a[data-back-link='true']")
    expect(back_link["href"]).to eq(notifications_path)
    expect(back_link["data-turbo-prefetch"]).to eq("false")
  end

  it "disables Turbo prefetch when returning from announcements to notifications" do
    sign_in recipient

    get announcements_path

    back_link = parse_html.at_css("a[data-back-link='true']")
    expect(back_link["href"]).to eq(notifications_path)
    expect(back_link["data-turbo-prefetch"]).to eq("false")
  end

  it "does not disable Turbo prefetch on a back link to another destination" do
    post = actor.jjaeks.create!(target_user: recipient, content: "Profile post")
    sign_in recipient

    get jjaek_path(post, return_to: root_path)

    back_link = parse_html.at_css("a[data-back-link='true']")
    expect(back_link["href"]).to eq(root_path)
    expect(back_link["data-turbo-prefetch"]).to be_nil
  end

  it "shows the current user's notification list" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends)
    Notification.notify_profile_jjaek_created(jjaek)
    sign_in recipient

    get notifications_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("notifications.title"))
    expect(parse_html.at_css("article").text).to include(I18n.t("notifications.messages.profile_jjaek_created_html", actor_name: actor.name))
    expect(response.body).to include("user_profile_")
    expect(response.body).to include("_128")
    expect(response.body).to include(%(alt="#{actor.name}"))
    expect(response.body).to include(jjaek_path(jjaek))
  end

  it "shows an applicant identity and links a membership request to current member management" do
    group = Group.create!(group_admin: recipient, name: "Approval circle", group_type: :approval_group, lifecycle_status: :active)
    event = GroupMembershipEvent.create!(group:, user: actor, actor:, event_type: :requested_to_join)
    Notification.create!(recipient:, actor:, action: :group_membership_requested_to_join, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(actor.name, group.name, "가입을 신청했습니다")
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(article.at_css("a")["href"]).to eq(group_members_path(group))
  end

  it "falls back for a membership request when the recipient is no longer group admin" do
    group = Group.create!(group_admin: actor, name: "Other circle", group_type: :approval_group, lifecycle_status: :active)
    event = GroupMembershipEvent.create!(group:, user: actor, actor:, event_type: :requested_to_join)
    Notification.create!(recipient:, actor:, action: :group_membership_requested_to_join, notifiable: event)
    sign_in recipient

    get notifications_path

    expect(parse_html.at_css("article a")["href"]).to eq(groups_path)
  end

  it "shows membership approval without the admin identity and links to the readable group" do
    group = Group.create!(group_admin: actor, name: "Approved circle", group_type: :approval_group, lifecycle_status: :active)
    event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :approved)
    Notification.create!(recipient:, actor:, action: :group_membership_approved, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 가입 신청을 승인했습니다.")
    expect(article.text).not_to include(actor.name)
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(group_path(group))

    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    get notifications_path
    expect(parse_html.at_css("article a")["href"]).to eq(groups_path)
  end

  it "keeps a rejection notification readable after the membership is deleted" do
    group = Group.create!(group_admin: actor, name: "Declined circle", group_type: :approval_group, lifecycle_status: :active)
    membership = group.group_memberships.create!(user: recipient, status: :pending)
    event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :request_rejected)
    membership.destroy!
    Notification.create!(recipient:, actor:, action: :group_membership_request_rejected, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 가입 신청을 거절했습니다.")
    expect(article.text).not_to include(actor.name, "사유")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(group_path(group))

    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    get notifications_path
    expect(parse_html.at_css("article a")["href"]).to eq(groups_path)
  end

  it "shows a cancelled join request with applicant identity and current members access" do
    group = Group.create!(group_admin: recipient, name: "Approval circle", group_type: :approval_group, lifecycle_status: :active)
    event = GroupMembershipEvent.create!(group:, user: actor, actor:, event_type: :join_request_cancelled)
    Notification.create!(recipient:, actor:, action: :group_membership_join_request_cancelled, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(actor.name, group.name, "가입 신청을 취소했습니다")
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(article.at_css("a")["href"]).to eq(group_members_path(group))

    group.group_memberships.create!(user: actor, status: :active)
    group.update!(group_admin: actor)
    get notifications_path
    expect(parse_html.at_css("article a")["href"]).to eq(groups_path)
  end

  it "shows removal without the admin identity after membership deletion" do
    group = Group.create!(group_admin: actor, name: "Private circle", group_type: :private_group, lifecycle_status: :active)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :removed)
    GroupMembershipRemoval.create!(group:, user: recipient, removed_by: actor)
    membership.destroy!
    Notification.create!(recipient:, actor:, action: :group_membership_removed, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 나를 내보냈습니다.")
    expect(article.text).not_to include(actor.name, "사유")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  it "shows a ban from its audit attribution without the admin identity or internal note" do
    group = Group.create!(group_admin: actor, name: "Private circle", group_type: :private_group, lifecycle_status: :active)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    ban = group.group_member_bans.create!(user: recipient)
    action = ModerationAction.create!(target: ban, actor:, action_type: :ban_from_group,
                                      public_reason: "Group rule", internal_note: "PRIVATE_NOTE")
    membership.destroy!
    Notification.create!(recipient:, actor:, action: :group_member_banned, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 이용을 제한했습니다.", "Group rule")
    expect(article.text).not_to include(actor.name, "PRIVATE_NOTE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  it "shows an unban after the ban row is deleted without restoring private group access" do
    group = Group.create!(group_admin: actor, name: "Private circle", group_type: :private_group, lifecycle_status: :active)
    ban = group.group_member_bans.create!(user: recipient)
    original = ModerationAction.create!(target: ban, actor:, action_type: :ban_from_group, public_reason: "Rule")
    action = ModerationAction.create!(target: ban, actor:, action_type: :unban_from_group,
                                      public_reason: "Resolved", internal_note: "PRIVATE_NOTE", reversal_of: original)
    ban.destroy!
    Notification.create!(recipient:, actor:, action: :group_member_unbanned, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 이용 제한을 해제했습니다.", "회원 자격은 자동으로 복구되지 않습니다", "Resolved")
    expect(article.text).not_to include(actor.name, "PRIVATE_NOTE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  it "links an unban to a currently readable group after the ban row is deleted" do
    group = Group.create!(group_admin: actor, name: "Public circle", group_type: :public_group, lifecycle_status: :active)
    ban = group.group_member_bans.create!(user: recipient)
    original = ModerationAction.create!(target: ban, actor:, action_type: :ban_from_group, public_reason: "Rule")
    action = ModerationAction.create!(target: ban, actor:, action_type: :unban_from_group,
                                      public_reason: "Resolved", reversal_of: original)
    ban.destroy!
    Notification.create!(recipient:, actor:, action: :group_member_unbanned, notifiable: action)
    sign_in recipient

    get notifications_path

    expect(parse_html.at_css("article a")["href"]).to eq(group_path(group))
  end

  it "shows the inviting admin and links an invitation to the club list" do
    group = Group.create!(group_admin: actor, name: "Reading circle", group_type: :private_group, lifecycle_status: :active)
    event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :invited)
    Notification.create!(recipient:, actor:, action: :group_membership_invited, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(I18n.t("notifications.messages.group_membership_invited_html", actor_name: actor.name, group_name: group.name))
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  it "shows invitation acceptance to the current admin and falls back after an admin change" do
    group = Group.create!(group_admin: recipient, name: "Reading circle", group_type: :private_group, lifecycle_status: :active)
    group.group_memberships.create!(user: actor, status: :active)
    event = GroupMembershipEvent.create!(group:, user: actor, actor:, event_type: :invitation_accepted)
    Notification.create!(recipient:, actor:, action: :group_membership_invitation_accepted, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include(I18n.t("notifications.messages.group_membership_invitation_accepted_html", actor_name: actor.name, group_name: group.name))
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(article.at_css("a")["href"]).to eq(group_members_path(group))

    group.update!(group_admin: actor)
    get notifications_path
    expect(parse_html.at_css("article a")["href"]).to eq(group_path(group))
  end

  it "shows invitation decline after membership deletion and falls back when the former admin loses access" do
    group = Group.create!(group_admin: recipient, name: "Reading circle", group_type: :private_group, lifecycle_status: :active)
    invitation = group.group_memberships.create!(user: actor, status: :invited)
    event = GroupMembershipEvent.create!(group:, user: actor, actor:, event_type: :invitation_declined)
    invitation.destroy!
    Notification.create!(recipient:, actor:, action: :group_membership_invitation_declined, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include(I18n.t("notifications.messages.group_membership_invitation_declined_html", actor_name: actor.name, group_name: group.name))
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(article.at_css("a")["href"]).to eq(group_members_path(group))

    group.group_memberships.create!(user: actor, status: :active)
    group.update!(group_admin: actor)
    group.group_memberships.find_by!(user: recipient).destroy!
    get notifications_path
    expect(parse_html.at_css("article a")["href"]).to eq(groups_path)
  end

  it "shows invitation revocation after membership deletion and links to the club list" do
    group = Group.create!(group_admin: actor, name: "Reading circle", group_type: :private_group, lifecycle_status: :active)
    invitation = group.group_memberships.create!(user: recipient, status: :invited)
    event = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type: :invitation_revoked)
    invitation.destroy!
    Notification.create!(recipient:, actor:, action: :group_membership_invitation_revoked, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(I18n.t("notifications.messages.group_membership_invitation_revoked_html", actor_name: actor.name, group_name: group.name))
    expect(article.text).to include("초대를 취소했습니다")
    expect(article.text).not_to include("철회")
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  %w[group_membership_invitation_accepted group_membership_invitation_declined].each do |action|
    it "links #{action} to members when the recipient is a global admin" do
      recipient.update_column(:global_admin, true)
      group = Group.create!(group_admin: actor, name: "Reading circle", group_type: :private_group, lifecycle_status: :active)
      invitee = User.create!(name: "Invitee", email: "#{action}-invitee@example.com", password: "password123!")
      event_type = action.delete_prefix("group_membership_")
      event = GroupMembershipEvent.create!(group:, user: invitee, actor: invitee, event_type:)
      Notification.create!(recipient:, actor: invitee, action:, notifiable: event)
      sign_in recipient

      get notifications_path

      expect(parse_html.at_css("article a")["href"]).to eq(group_members_path(group))
    end
  end

  it "shows the opening applicant to reviewers and keeps the application detail out of the card" do
    recipient.update_column(:global_admin, true)
    group = Group.create!(group_admin: actor, name: "Review club", group_type: :private_group, application_purpose: "PRIVATE_APPLICATION")
    event = GroupLifecycleEvent.create!(group:, actor:, event_type: :opening_requested, detail: "PRIVATE_DETAIL")
    Notification.create!(recipient:, actor:, action: :group_opening_requested, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{actor.name}님이 #{group.name} 개설을 신청했습니다.")
    applicant, club = article.css("[data-notification-identity]")
    expect([ applicant, club ].map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(applicant.at_css("img")["alt"]).to eq(actor.name)
    expect(club.at_css("[data-icon='users-round']")).to be_present
    expect(article.text).not_to include("PRIVATE_APPLICATION", "PRIVATE_DETAIL")
    expect(article.at_css("[data-notification-public-reason]")).to be_nil
    expect(article.at_css("a")["href"]).to eq(admin_group_path(group))

    recipient.update_column(:global_admin, false)
    get notifications_path
    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("새 동아리 개설 신청", group.name)
    expect(article.text).not_to include(actor.name, "PRIVATE_APPLICATION", "PRIVATE_DETAIL")
    expect(article.at_css("[data-notification-identity]")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)

    recipient.update_column(:global_admin, true)
    actor.update_column(:withdrawn_at, Time.current)
    get notifications_path
    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("새 동아리 개설 신청", group.name)
    expect(article.text).not_to include(actor.name)
    expect(article.at_css("a")["href"]).to eq(admin_group_path(group))
  end

  it "shows the historic reactivation applicant after an admin transfer and falls back after withdrawal" do
    recipient.update_column(:global_admin, true)
    successor = User.create!(name: "Successor", email: "reactivation-successor@example.com", password: "password123!")
    group = Group.create!(group_admin: actor, name: "Returning club", lifecycle_status: :active)
    group.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "PRIVATE_CLOSURE")
    group.update!(lifecycle_status: :pending_approval)
    event = group.lifecycle_events.create!(actor:, event_type: :reactivation_requested)
    Notification.create!(recipient:, actor:, action: :group_reactivation_requested, notifiable: event)
    group.update!(lifecycle_status: :active)
    group.group_memberships.create!(user: successor, status: :active)
    group.transfer_admin_to!(successor, by: actor)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{actor.name}님이 #{group.name} 재운영을 신청했습니다.")
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
    expect(article.text).not_to include(successor.name, "PRIVATE_CLOSURE")
    expect(article.at_css("a")["href"]).to eq(admin_group_path(group))

    actor.update_column(:withdrawn_at, Time.current)
    get notifications_path
    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("동아리 재운영 신청", group.name)
    expect(article.text).not_to include(actor.name, successor.name)
    expect(article.at_css("img")).to be_nil
  end

  it "shows a closure without its reason and falls back when the club is unreadable" do
    group = Group.create!(group_admin: actor, name: "Private club", group_type: :private_group, lifecycle_status: :active)
    event = GroupLifecycleEvent.create!(group:, actor:, event_type: :operations_closed, detail: "PRIVATE_CLOSURE")
    Notification.create!(recipient:, actor:, action: :group_operations_closed, notifiable: event)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 운영을 종료했습니다.")
    expect(article.text).not_to include(actor.name, "PRIVATE_CLOSURE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end

  it "links lifecycle approvals and admin-role changes only to a currently readable group" do
    group = Group.create!(group_admin: actor, name: "Public club", group_type: :public_group, lifecycle_status: :active)
    approval = GroupLifecycleEvent.create!(group:, actor:, event_type: :opening_approved)
    Notification.create!(recipient:, actor:, action: :group_opening_approved, notifiable: approval)
    %i[admin_role_granted admin_role_revoked].each do |event_type|
      role_change = GroupMembershipEvent.create!(group:, user: recipient, actor:, event_type:)
      Notification.create!(recipient:, actor:, action: "group_#{event_type}", notifiable: role_change)
    end
    sign_in recipient

    get notifications_path
    articles = parse_html.css("article")
    expect(articles.map { |article| article.at_css("a")["href"] }).to eq([ group_path(group) ] * 3)
    approval_card = articles.find { |article| article.text.include?("시스템 관리자") }
    role_cards = articles.select { |article| article.text.include?("관리자 권한") }
    expect(notification_text(approval_card)).to include("시스템 관리자가 #{group.name} 개설을 승인했습니다.")
    expect(approval_card.css("img").map { |img| img["src"] }).to contain_exactly(a_string_including("system_admin_128"))
    expect(role_cards.map { |article| notification_text(article.at_css("a > p")) }).to contain_exactly(
      "#{group.name}에서 내 관리자 권한이 해제되었습니다.", "#{group.name}에서 내게 관리자 권한이 부여되었습니다."
    )
    role_cards.each do |card|
      expect(card.css("img")).to be_empty
    end
    expect(articles.map(&:text).join).not_to include(actor.name)

    group.update!(group_type: :private_group)
    get notifications_path
    expect(parse_html.css("article a").map { |link| link["href"] }).to eq([ groups_path ] * 3)
  end

  it "marks unread notifications as read when opening the list" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends)
    notification = Notification.notify_profile_jjaek_created(jjaek)
    sign_in recipient

    get notifications_path

    expect(notification.reload.read_at).to be_present
  end

  context "when an unread notification is present" do
    let(:notification) do
      post = actor.jjaeks.create!(target_user: recipient, content: "Unread notification")
      Notification.notify_profile_jjaek_created(post)
    end

    before do
      notification
      sign_in recipient
    end

    it "leaves the notification unread on HEAD" do
      head notifications_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to be_empty
      expect(notification.reload.read_at).to be_nil
    end

    { "X-Sec-Purpose" => "prefetch", "Sec-Purpose" => "prefetch;prerender", "Purpose" => "prefetch" }.each do |header, value|
      it "leaves the notification unread on prefetch with #{header}" do
        get notifications_path, headers: { header => value }

        expect(response).to have_http_status(:ok)
        expect(notification.reload.read_at).to be_nil
      end
    end

    it "rejects a JSON URL without marking the notification as read" do
      get notifications_path(format: :json)

      expect(response).to have_http_status(:not_acceptable)
      expect(notification.reload.read_at).to be_nil
    end

    it "rejects a JSON-only Accept header without marking the notification as read" do
      get notifications_path, headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:not_acceptable)
      expect(notification.reload.read_at).to be_nil
    end

    it "renders HTML and marks the notification as read when Turbo also accepts HTML" do
      get notifications_path, headers: { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" }

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/html")
      expect(notification.reload.read_at).to be_present
    end
  end

  it "displays twenty notifications and marks all notifications present on entry as read" do
    received_at = Time.current.change(usec: 0)
    posts = Array.new(23) do |index|
      post = actor.jjaeks.create!(target_user: recipient, content: "Notification #{index}")
      Notification.create!(recipient:, actor:, action: :profile_jjaek_created, notifiable: post,
        created_at: received_at, read_at: (received_at if index == 22))
      post
    end
    paths = posts.reverse.map { |post| jjaek_path(post, return_to: notifications_path) }
    sign_in recipient

    loaded = Hash.new(0)
    subscriber = lambda do |*args|
      payload = args.last
      loaded[payload[:class_name]] += payload[:record_count]
    end
    ActiveSupport::Notifications.subscribed(subscriber, "instantiation.active_record") do
      get notifications_path
    end

    expect(response).to have_http_status(:ok)
    page = parse_html
    articles = page.css("article")
    expect(articles.css("a").map { |link| link["href"] }).to eq(paths.first(20))
    expect(articles.select { |article| article["class"].include?("opacity-60") }).to eq([ articles.first ])
    expect(loaded.values_at("Notification", "Jjaek")).to eq([ 20, 20 ])
    expect(recipient.received_notifications.unread).to be_empty

    next_page = page.at_css("a[href='#{notifications_path(page: 2)}']")
    expect(next_page).to be_present
    expect(next_page["data-turbo-prefetch"]).to eq("false")
    get next_page["href"]

    expect(response).to have_http_status(:ok)
    previous_page = parse_html.at_css("a[href='#{notifications_path(page: 1)}']")
    expect(previous_page).to be_present
    expect(previous_page["data-turbo-prefetch"]).to eq("false")
    articles = parse_html.css("article")
    expect(articles.css("a").map { |link| link["href"] }).to eq(paths.drop(20))
    expect(articles.map { |article| article["class"] }).to all(include("opacity-60"))
  end

  it "clears the rendered badge after reading only the current user's notifications" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends)
    notification = Notification.notify_profile_jjaek_created(jjaek)
    other_user = User.create!(name: "Other", email: "other-notifications@example.com", password: "password123!", password_confirmation: "password123!")
    other_notification = Notification.create!(recipient: other_user, actor:, action: :profile_jjaek_created, notifiable: jjaek)
    sign_in recipient

    get notifications_path

    expect(notification.reload.read_at).to be_present
    expect(other_notification.reload.read_at).to be_nil
    expect(parse_html.at_css("#notification-badge-container #notification-badge")).to be_nil
  end

  it "renders newly unread notifications clearly before marking them read" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends)
    Notification.notify_profile_jjaek_created(jjaek)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article["class"]).not_to include("opacity-60")
  end

  it "renders already read notifications with weaker visual weight" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "PROFILE_NOTIFICATION", visibility: :book_friends)
    Notification.notify_profile_jjaek_created(jjaek).update!(read_at: Time.current)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article["class"]).to include("opacity-60")
  end

  it "does not change a pending book friendship when reading its notification" do
    friendship = actor.requested_book_friendships.create!(addressee: recipient)
    Notification.notify_book_friendship_requested(friendship)
    sign_in recipient

    get notifications_path

    expect(friendship.reload).to be_pending
  end

  it "links a book friendship request notification to the received requests section" do
    friendship = actor.requested_book_friendships.create!(addressee: recipient)
    Notification.notify_book_friendship_requested(friendship)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(card.text).to include("#{actor.name}님이 책친구를 신청했습니다.")
    expect(card.at_css("[data-notification-identity]").text).to eq(actor.name)
    expect(card.at_css("a")["href"]).to eq(account_relationships_path(tab: "received_book_friend_requests", anchor: "received-book-friend-requests"))
    expect(card.at_css("a")["data-turbo-prefetch"]).to eq("false")

    get card.at_css("a")["href"].split("#", 2).first
    expect(response).to have_http_status(:ok)
  end

  it "links a legacy request to the home entry point when the recipient is now a system administrator" do
    friendship = actor.requested_book_friendships.create!(addressee: recipient)
    notification = Notification.notify_book_friendship_requested(friendship)
    recipient.update_column(:global_admin, true)
    sign_in recipient

    get notifications_path

    expect(response).to have_http_status(:ok)
    expect(parse_html.at_css("article a")["href"]).to eq(root_path)
    expect(notification.reload).to be_book_friendship_requested
  end

  it "shows an accepted request with the actor avatar and profile link after the friendship is deleted" do
    friendship = recipient.requested_book_friendships.create!(addressee: actor, status: :accepted)
    notification = Notification.notify_book_friendship_accepted(friendship)
    friendship.destroy!
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification.reload).to be_book_friendship_accepted
    expect(article.text).to include(I18n.t("notifications.messages.book_friendship_accepted_html", actor_name: actor.name))
    expect(article.at_css("img")["alt"]).to eq(actor.name)
    expect(article.at_css("a")["href"]).to eq(user_path(actor))

    get article.at_css("a")["href"]
    expect(response).to have_http_status(:ok)
  end

  it "links a legacy acceptance to home when the accepting user is now a system administrator" do
    friendship = recipient.requested_book_friendships.create!(addressee: actor, status: :accepted)
    notification = Notification.notify_book_friendship_accepted(friendship)
    actor.update_column(:global_admin, true)
    sign_in recipient

    get notifications_path

    expect(response).to have_http_status(:ok)
    expect(parse_html.at_css("article a")["href"]).to eq(root_path)
    expect(notification.reload).to be_book_friendship_accepted
  end

  it "links a comment notification to the commented jjaek" do
    jjaek = recipient.jjaeks.create!(content: "COMMENTED_JJAEK")
    comment = jjaek.comments.create!(user: actor, content: "COMMENT_NOTIFICATION")
    Notification.notify_comment_created(comment)
    sign_in recipient

    get notifications_path

    expect(response.body).to include(jjaek_path(jjaek))
    expect(parse_html.at_css("article").text).to include("#{actor.name}님이 내 짹에 댓글을 남겼습니다.")
  end

  it "pairs escaped club and actor names with inline avatars in the same card link" do
    actor.update!(name: "Reader <i data-injected='actor'>")
    group = Group.create!(lifecycle_status: :active, group_admin: recipient, name: "함께 읽기 <i data-injected='group'>", group_type: :private_group)
    group.group_memberships.create!(user: actor, status: :active)
    File.open(Rails.root.join("app/assets/images/logo/main_bk_mobile_480.webp")) do |file|
      group.profile_image.attach(io: file, filename: "club.webp", content_type: "image/webp",
                                 metadata: { group_image: true, group_id: group.id, group_image_kind: "profile_image" })
    end
    expect(group.reload.profile_image).to be_attached
    jjaek = recipient.jjaeks.create!(group:, content: "GROUP_COMMENTED_JJAEK")
    comment = jjaek.comments.create!(user: actor, content: "GROUP_COMMENT_NOTIFICATION")
    Notification.notify_comment_created(comment)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(notification_text(card)).to include("#{group.name}에서 #{actor.name}님이 내 짹에 댓글을 남겼습니다.")
    expect(card.at_css("[data-injected]")).to be_nil
    expect(card.css("a").map { |link| link["href"] }).to eq([ jjaek_path(jjaek, return_to: notifications_path) ])
    club_identity, actor_identity = card.css("p [data-notification-identity]")
    expect(club_identity.xpath("./text()").text).to eq(group.name)
    expect(club_identity.next_sibling.text).to start_with("에서")
    expect(notification_text(club_identity)).to eq(group.name)
    expect(club_identity.at_css(".inline-block.align-middle > img.size-6")["src"]).to eq(group_image_path(group, group.profile_image_attachment, size: :card))
    expect(actor_identity.xpath("./text()").text).to eq(actor.name)
    expect(actor_identity.next_sibling.text).to start_with("님이")
    expect(actor_identity.text).to eq(actor.name)
    expect(actor_identity.at_css(".inline-block.align-middle > img.size-6")["alt"]).to eq(actor.name)
  ensure
    group&.profile_image&.blob&.delete if group&.profile_image&.attached?
  end

  it "describes a profile conversation without calling the other participant's Jjaek mine" do
    jjaek = actor.jjaeks.create!(target_user: recipient, content: "Profile conversation", visibility: :book_friends)
    comment = jjaek.comments.create!(user: actor, content: "Follow-up from the author")
    Notification.notify_comment_created(comment)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(card.text).to include("#{actor.name}님이 프로필 대화에 댓글을 남겼습니다.")
    expect(card.text).not_to include("내 짹")
    expect(card.at_css("a")["href"]).to eq(jjaek_path(jjaek, return_to: notifications_path))
    expect(card.at_css("[data-notification-identity] img")["alt"]).to eq(actor.name)
  end

  it "keeps an unreadable hidden comment's actor out of the card while retaining the parent link" do
    jjaek = recipient.jjaeks.create!(content: "Readable parent")
    comment = jjaek.comments.create!(user: actor, content: "Hidden reply")
    Notification.notify_comment_created(comment)
    comment.update!(hidden_at: Time.current)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(card.text).to include(I18n.t("notifications.messages.comment_unavailable"))
    expect(card.to_html).not_to include(actor.name, comment.content)
    expect(card.at_css("[data-notification-identity]")).to be_nil
    expect(card.at_css("a")["href"]).to eq(jjaek_path(jjaek, return_to: notifications_path))
  end

  it "links a requote notification to the new requote" do
    original = recipient.jjaeks.create!(content: "REQUOTE_SOURCE")
    requote = actor.jjaeks.create!(content: "REQUOTE_NOTIFICATION", quoted_jjaek: original)
    Notification.notify_requote_created(requote)
    sign_in recipient

    get notifications_path

    expect(response.body).to include(jjaek_path(requote))
    expect(parse_html.at_css("article").text).to include("#{actor.name}님이 내 짹을 개인 소식에 다시짹했습니다.")
  end

  it "names the destination in an accessible group requote notification" do
    group = Group.create!(lifecycle_status: :active, group_admin: recipient, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user: actor, status: :active)
    source = recipient.jjaeks.create!(content: "PUBLIC_SOURCE")
    requote = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "GROUP_REQUOTE")
    Notification.notify_requote_created(requote)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(notification_text(card)).to include("#{actor.name}님이 내 짹을 #{group.name}에 다시짹했습니다.")
    expect(card.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
  end

  it "names the same group in an accessible internal requote notification" do
    group = Group.create!(lifecycle_status: :active, group_admin: recipient, name: "Readers", group_type: :public_group)
    group.group_memberships.create!(user: actor, status: :active)
    source = recipient.jjaeks.create!(group:, content: "GROUP_SOURCE")
    requote = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "INTERNAL_REQUOTE")
    Notification.notify_requote_created(requote)
    sign_in recipient

    get notifications_path

    card = parse_html.at_css("article")
    expect(notification_text(card)).to include("#{actor.name}님이 내 짹을 #{group.name} 안에서 다시짹했습니다.")
    expect(card.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ actor.name, group.name ])
  end

  it "falls back safely when a private group quote recipient loses membership" do
    group_admin = User.create!(name: "Group admin", email: "private-requote-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "SECRET_GROUP_NAME", group_type: :private_group)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    group.group_memberships.create!(user: actor, status: :active)
    source = recipient.jjaeks.create!(group:, content: "SECRET_GROUP_SOURCE")
    quote = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "SECRET_GROUP_QUOTE")
    Notification.notify_requote_created(quote)
    expect(Notification.where(recipient:, notifiable: quote, action: :requote_created).count).to eq(1)

    membership.destroy!
    sign_in recipient
    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(I18n.t("notifications.messages.requote_unavailable"))
    expect(article.at_css("[data-notification-identity]")).to be_nil
    expect(article.text).not_to include(group.name, source.content, quote.content, actor.name)
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(root_path)
  end

  it "does not notify a group source author who cannot read the new quote" do
    group_admin = User.create!(name: "Group admin", email: "unreadable-requote-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private readers", group_type: :private_group)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    group.group_memberships.create!(user: actor, status: :active)
    source = recipient.jjaeks.create!(group:, content: "PRIVATE_SOURCE")
    membership.destroy!
    quote = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "PRIVATE_QUOTE")

    expect { Notification.notify_requote_created(quote) }.not_to change(Notification, :count)
  end

  it "does not notify a public source author about a private destination they cannot read" do
    group = Group.create!(lifecycle_status: :active, group_admin: actor, name: "Private destination", group_type: :private_group)
    source = recipient.jjaeks.create!(content: "PUBLIC_SOURCE")
    share = actor.jjaeks.create!(group:, quoted_jjaek: source, content: "PRIVATE_SHARE")

    expect { Notification.notify_requote_created(share) }.not_to change(Notification, :count)
  end

  it "hides a private group quote's comment notification after the recipient loses access" do
    group_admin = User.create!(name: "Group admin", email: "private-quote-comment-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "SECRET_COMMENT_GROUP", group_type: :private_group)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    group.group_memberships.create!(user: actor, status: :active)
    source = group_admin.jjaeks.create!(group:, content: "PRIVATE_COMMENT_SOURCE")
    quote = recipient.jjaeks.create!(group:, quoted_jjaek: source, content: "PRIVATE_QUOTE")
    comment = quote.comments.create!(user: actor, content: "PRIVATE_COMMENT")
    Notification.notify_comment_created(comment)
    membership.destroy!
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.text).to include(I18n.t("notifications.messages.comment_unavailable"))
    expect(article.at_css("[data-notification-identity]")).to be_nil
    expect(article.text).not_to include(group.name, source.content, quote.content, actor.name)
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(root_path)
  end

  it "shows platform moderation without the actor identity or internal note" do
    actor.update_column(:global_admin, true)
    action = ModerationAction.create!(target: recipient, actor:, action_type: :suspend,
                                      public_reason: "other", internal_note: "PRIVATE_INTERNAL_NOTE")
    Notification.create!(recipient:, actor:, action: :user_account_suspended, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("시스템 관리자가 내 계정을 정지했습니다.")
    expect(article.at_css("[data-notification-public-reason]").text).to include(User.suspension_reason_label("other"))
    expect(article.to_html).not_to include(actor.name, "PRIVATE_INTERNAL_NOTE")
    expect(article.css("img").map { |img| img["src"] }).to contain_exactly(a_string_including("system_admin_128"))
    expect(article.at_css("a")["href"]).to eq(user_path(recipient))

    restoration = ModerationAction.create!(target: recipient, actor:, action_type: :restore,
                                           public_reason: "Restored access", reversal_of: action)
    Notification.create!(recipient:, actor:, action: :user_account_restored, notifiable: restoration)
    get notifications_path
    expect(notification_text(parse_html.at_css("article"))).to include("시스템 관리자가 내 계정을 복구했습니다.", "Restored access")
  end

  it "shows group moderation as the club team while preserving the jjaek destination" do
    group = Group.create!(lifecycle_status: :active, group_admin: actor, name: "Reading club", group_type: :public_group)
    group.group_memberships.create!(user: recipient, status: :active)
    jjaek = recipient.jjaeks.create!(group:, content: "Moderated post")
    action = ModerationAction.create!(target: jjaek, actor:, action_type: :hide,
                                      public_reason: "other", moderation_authority: "group", internal_note: "PRIVATE_INTERNAL_NOTE")
    Notification.create!(recipient:, actor:, action: :jjaek_hidden, notifiable: action)
    actor.update_column(:global_admin, true)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 짹을 숨겼습니다.")
    expect(notification_text(article.at_css("[data-notification-identity]"))).to eq(group.name)
    expect(article.at_css("[data-notification-identity] .inline-block.align-middle [data-icon='users-round']")).to be_present
    expect(article.text).to include(I18n.t("jjaeks.moderation.reasons.other"))
    expect(article.to_html).not_to include(actor.name, "PRIVATE_INTERNAL_NOTE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(jjaek_path(jjaek, return_to: notifications_path))

    I18n.with_locale(:en) { get notifications_path }
    expect(notification_text(parse_html.at_css("article a > p"))).to eq("#{group.name} hid my Jjaek.")
  end

  { jjaek: "짹", comment: "댓글" }.each do |content_type, label|
    it "shows the readable club for a system-admin #{content_type} hide and restore using the recorded authority" do
      actor.update_column(:global_admin, true)
      group = Group.create!(group_admin: recipient, name: "Private reading club", group_type: :private_group, lifecycle_status: :active)
      member = User.create!(name: "Club member", email: "moderated-#{content_type}@example.com", password: "password123!")
      membership = group.group_memberships.create!(user: member, status: :active)
      post = member.jjaeks.create!(group:, content: "PRIVATE_POST_CONTENT")
      target = content_type == :comment ? post.comments.create!(user: member, content: "PRIVATE_COMMENT_CONTENT") : post
      hide = ModerationAction.create!(target:, actor:, action_type: :hide, moderation_authority: "platform",
                                      public_reason: "other", internal_note: "PRIVATE_HIDE_NOTE")
      restore = ModerationAction.create!(target:, actor:, action_type: :restore, moderation_authority: "platform",
                                         public_reason: "Review complete", internal_note: "PRIVATE_RESTORE_NOTE", reversal_of: hide)
      Notification.create!(recipient: member, actor:, action: "#{content_type}_hidden", notifiable: hide)
      Notification.create!(recipient: member, actor:, action: "#{content_type}_restored", notifiable: restore)
      actor.update_column(:global_admin, false)
      sign_in member

      get notifications_path

      cards = parse_html.css("article")
      expect(cards.map { |card| notification_text(card.at_css("a > p")) }).to contain_exactly(
        "#{group.name}에서 시스템 관리자가 내 #{label}을 숨겼습니다.", "#{group.name}에서 시스템 관리자가 내 #{label}을 복구했습니다."
      )
      expect(cards.map { |card| notification_text(card.at_css("[data-notification-public-reason] p:last-child")) }).to contain_exactly(
        I18n.t("jjaeks.moderation.reasons.other"), "Review complete"
      )
      destination = jjaek_path(post, return_to: notifications_path, anchor: ("comment_#{target.id}" if content_type == :comment))
      cards.each do |card|
        identities = card.css("[data-notification-identity]")
        expect(identities.map { |node| notification_text(node) }).to eq([ group.name, "시스템 관리자" ])
        expect(identities.first.at_css("[data-icon='users-round']")).to be_present
        expect(card.css("img[src*='system_admin_128']").size).to eq(1)
        expect(card.css("a").map { |link| link["href"] }).to eq([ destination ])
      end
      expect(cards.to_html).not_to include(actor.name, "PRIVATE_HIDE_NOTE", "PRIVATE_RESTORE_NOTE", "PRIVATE_POST_CONTENT", "PRIVATE_COMMENT_CONTENT")

      I18n.with_locale(:en) { get notifications_path }
      subject_name = content_type == :jjaek ? "Jjaek" : "comment"
      expect(parse_html.css("article").map { |card| notification_text(card.at_css("a > p")) }).to contain_exactly(
        "In #{group.name}, System admin hid my #{subject_name}.",
        "In #{group.name}, System admin restored my #{subject_name}."
      )

      membership.destroy!
      get notifications_path

      cards = parse_html.css("article")
      expect(cards.map { |card| notification_text(card.at_css("a > p")) }).to contain_exactly(
        "시스템 관리자가 내 #{label}을 숨겼습니다.", "시스템 관리자가 내 #{label}을 복구했습니다."
      )
      expect(cards.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ "시스템 관리자", "시스템 관리자" ])
      expect(cards.css("a").map { |link| link["href"] }).to eq([ groups_path, groups_path ])
    end
  end

  it "falls back to the club list when a group operation target is no longer readable" do
    group = Group.create!(lifecycle_status: :active, group_admin: actor, name: "Private club", group_type: :private_group)
    action = ModerationAction.create!(target: group, actor:, action_type: :suspend_group_operation, public_reason: "other")
    Notification.create!(recipient:, actor:, action: :group_operation_suspended, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("시스템 관리자가 #{group.name}의 운영을 정지했습니다.", Group.suspension_reason_label("other"))
    expect(article.at_css("a")["href"]).to eq(groups_path)

    restoration = ModerationAction.create!(target: group, actor:, action_type: :restore_group_operation,
                                           public_reason: "Review complete", reversal_of: action)
    Notification.create!(recipient:, actor:, action: :group_operation_restored, notifiable: restoration)
    get notifications_path
    expect(notification_text(parse_html.at_css("article"))).to include("시스템 관리자가 #{group.name}의 운영을 복구했습니다.", "Review complete")
  end

  it "falls back safely when a moderated comment has been deleted" do
    group = Group.create!(group_admin: recipient, name: "Reading club", lifecycle_status: :active)
    jjaek = recipient.jjaeks.create!(content: "Parent", group:)
    comment = jjaek.comments.create!(user: recipient, content: "Comment")
    action = ModerationAction.create!(target: comment, actor:, action_type: :hide,
                                      public_reason: "other", moderation_authority: "platform")
    Notification.create!(recipient:, actor:, action: :comment_hidden, notifiable: action)
    comment.destroy!
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.at_css("a")["href"]).to eq(user_path(recipient))
    expect(notification_text(article.at_css("a > p"))).to eq("시스템 관리자가 내 댓글을 숨겼습니다.")
    expect(article.css("[data-notification-identity]").map { |node| notification_text(node) }).to eq([ "시스템 관리자" ])
  end

  it "links a moderated comment to its readable parent context" do
    jjaek = recipient.jjaeks.create!(content: "Parent")
    comment = jjaek.comments.create!(user: recipient, content: "Comment")
    action = ModerationAction.create!(target: comment, actor:, action_type: :hide,
                                      public_reason: "other", moderation_authority: "platform")
    Notification.create!(recipient:, actor:, action: :comment_hidden, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(article.at_css("a")["href"]).to eq(jjaek_path(jjaek, return_to: notifications_path, anchor: "comment_#{comment.id}"))
    expect(notification_text(article.at_css("a > p"))).to eq("시스템 관리자가 내 댓글을 숨겼습니다.")

    I18n.with_locale(:en) { get notifications_path }
    expect(notification_text(parse_html.at_css("article a > p"))).to eq("System admin hid my comment.")
  end

  it "does not link to a moderated jjaek that the recipient can no longer read" do
    jjaek = actor.jjaeks.create!(content: "Private post", visibility: :private_jjaek)
    action = ModerationAction.create!(target: jjaek, actor:, action_type: :hide,
                                      public_reason: "other", moderation_authority: "platform")
    Notification.create!(recipient:, actor:, action: :jjaek_hidden, notifiable: action)
    sign_in recipient

    get notifications_path

    expect(parse_html.at_css("article a")["href"]).to eq(user_path(recipient))
  end

  it "shows membership activity suspension as a club action without revealing the admin" do
    group = Group.create!(lifecycle_status: :active, group_admin: actor, name: "Reading circle", group_type: :private_group)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    action = ModerationAction.create!(target: membership, actor:, action_type: :suspend_activity,
                                      public_reason: "Group rule", internal_note: "PRIVATE_INTERNAL_NOTE")
    Notification.create!(recipient:, actor:, action: :group_member_activity_suspended, notifiable: action)
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 활동을 정지했습니다.", "Group rule")
    expect(article.text).not_to include(actor.name, "PRIVATE_INTERNAL_NOTE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(group_path(group))
  end

  it "shows membership activity restoration and falls back safely after membership removal" do
    group = Group.create!(lifecycle_status: :active, group_admin: actor, name: "Private circle", group_type: :private_group)
    membership = group.group_memberships.create!(user: recipient, status: :active)
    suspension = ModerationAction.create!(target: membership, actor:, action_type: :suspend_activity, public_reason: "Original")
    resolution = "Resolved <i data-injected='reason'>"
    restoration = ModerationAction.create!(target: membership, actor:, action_type: :restore_activity,
                                           public_reason: resolution, internal_note: "PRIVATE_RESTORE_NOTE", reversal_of: suspension)
    Notification.create!(recipient:, actor:, action: :group_member_activity_restored, notifiable: restoration)
    membership.destroy!
    sign_in recipient

    get notifications_path

    article = parse_html.at_css("article")
    expect(notification_text(article)).to include("#{group.name}에서 내 활동을 복구했습니다.")
    expect(article.at_css("[data-notification-public-reason]").text).to include(resolution)
    expect(article.at_css("[data-injected]")).to be_nil
    expect(article.text).not_to include(actor.name, "PRIVATE_RESTORE_NOTE")
    expect(article.at_css("img")).to be_nil
    expect(article.at_css("a")["href"]).to eq(groups_path)
  end
end
