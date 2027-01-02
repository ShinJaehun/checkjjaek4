require "rails_helper"

RSpec.describe "Groups", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "groups-reader@example.com", password: "password123!", password_confirmation: "password123!") }

  it "requires sign in" do
    get groups_path

    expect(response).to redirect_to(new_user_session_path)
  end

  it "uses the ID and Korean name in public URLs while retaining old names and numeric links" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "독서 모임", group_type: :public_group)
    same_named_group = Group.create!(lifecycle_status: :active, group_admin: user, name: "독서 모임", group_type: :public_group)
    old_path = group_path(group)
    expect(CGI.unescape(old_path)).to eq("/groups/#{group.id}-독서-모임")
    expect(group_path(same_named_group)).not_to eq(old_path)

    group.update!(name: "새 모임")
    sign_in user

    get old_path
    expect(response).to have_http_status(:ok)
    get "/groups/#{group.id}"
    expect(response).to have_http_status(:ok)
    get group_path(group)
    expect(response).to have_http_status(:ok)
  end

  it "resolves a nested member path by group ID even with a name suffix" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "독서 모임", group_type: :public_group)
    sign_in user

    get group_members_path(group)

    expect(response).to have_http_status(:ok)
  end

  it "lets a signed-in user create a public group with an group_admin membership" do
    sign_in user

    expect {
      post groups_path, params: { group: { name: "Readers", description: "Read together", group_type: "public_group", application_purpose: "Build a reading community" } }
    }.to change(Group, :count).by(1).and change(GroupMembership, :count).by(1)

    group = Group.last
    expect(group.group_admin).to eq(user)
    expect(group).to be_pending_approval
    expect(group.application_purpose).to eq("Build a reading community")
    expect(group.group_memberships.find_by(user: user)).to be_active
    event = group.lifecycle_events.sole
    expect(event).to be_opening_requested
    expect(event.actor).to eq(user)
    expect(event.detail).to eq("Build a reading community")
    expect(response).to redirect_to(group_path(group))
  end

  it "denies opening a group to the system administrator" do
    global_admin = User.create!(name: "Global admin", email: "group-creator-global-admin@example.com", password: "password123!", global_admin: true)
    sign_in global_admin

    get new_group_path
    expect(response).to redirect_to(root_path)
    counts = [ Group.count, GroupMembership.count, GroupLifecycleEvent.count ]
    post groups_path, params: { group: { name: "Admin readers", group_type: "public_group", application_purpose: "Operate directly" } }
    expect([ Group.count, GroupMembership.count, GroupLifecycleEvent.count ]).to eq(counts)
    expect(response).to redirect_to(root_path)
  end

  it "renders 422 when an application purpose is missing" do
    sign_in user

    post groups_path, params: { group: { name: "Readers", group_type: "public_group", application_purpose: "" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(Group.find_by(name: "Readers")).to be_nil
  end

  it "rolls back the group and group_admin membership when opening event creation fails" do
    sign_in user
    allow(GroupLifecycleEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupLifecycleEvent.new))
    group_count = Group.count
    membership_count = GroupMembership.count
    event_count = GroupLifecycleEvent.count
    post groups_path, params: {
      group: {
        name: "Atomic application",
        group_type: "public_group",
        application_purpose: "Test transactions"
      }
    }

    expect(response).to have_http_status(:unprocessable_content)
    expect(Group.count).to eq(group_count)
    expect(GroupMembership.count).to eq(membership_count)
    expect(GroupLifecycleEvent.count).to eq(event_count)
  end

  it "shows a pending group to its group_admin but not to another user" do
    group = Group.create!(group_admin: user, name: "Pending application", group_type: :public_group, application_purpose: "Read more together")
    other_user = User.create!(name: "Other", email: "pending-group-other@example.com", password: "password123!", password_confirmation: "password123!")

    sign_in user
    get groups_path
    expect(response.body).to include(group.name, "승인 대기")
    get group_path(group)
    identity = Nokogiri::HTML(response.body).at_css("[data-group-identity-summary]")
    expect(identity.at_css("[data-field='active-member-count']").text.strip).to eq("회원 0명")
    expect(identity.at_css("[data-member-preview]")).to be_nil

    sign_in other_user
    get groups_path
    expect(response.body).not_to include(group.name)
    get group_path(group)
    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
  end

  it "allows private group creation with an group_admin membership" do
    sign_in user

    expect {
      post groups_path, params: { group: { name: "Private", group_type: "private_group", application_purpose: "Private reading circle" } }
    }.to change(Group, :count).by(1).and change(GroupMembership, :count).by(1)

    expect(Group.last.group_memberships.find_by(user: user)).to be_active
    expect(response).to redirect_to(group_path(Group.last))
  end


  it "shows only the current user's invitations outside the discoverable list" do
    group_admin = User.create!(name: "Group admin", email: "invitation-group_admin@example.com", password: "password123!", password_confirmation: "password123!")
    other = User.create!(name: "Other", email: "invitation-other@example.com", password: "password123!", password_confirmation: "password123!")
    invited_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Invitation only", group_type: :private_group)
    active_invited_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Active invitation", group_type: :private_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Someone else's invitation", group_type: :private_group)
    suspended_invitation = invited_group.group_memberships.create!(user: user, status: :invited)
    active_invitation = active_invited_group.group_memberships.create!(user: user, status: :invited)
    other_group.group_memberships.create!(user: other, status: :invited)
    invited_group.update!(operation_suspended_at: Time.current)
    sign_in user

    get groups_path

    page = Nokogiri::HTML(response.body)
    suspended_card = page.css("article").find { |node| node.text.include?(invited_group.name) }
    active_card = page.css("article").find { |node| node.text.include?(active_invited_group.name) }
    expect(response.body).to include("받은 동아리 초대", invited_group.name, active_invited_group.name)
    expect(response.body).not_to include(other_group.name)
    expect(suspended_card.text).to include("운영 정지", "운영 정지 중에는 초대를 수락할 수 없습니다.")
    expect(suspended_card.at_css(%(form[action="#{accept_group_group_membership_path(invited_group, suspended_invitation)}"]))).to be_nil
    expect(suspended_card.at_css(%(form[action="#{decline_group_group_membership_path(invited_group, suspended_invitation)}"]))).to be_present
    expect(active_card.text).to include("운영 중")
    expect(active_card.at_css(%(form[action="#{accept_group_group_membership_path(active_invited_group, active_invitation)}"]))).to be_present
    expect(active_card.at_css(%(form[action="#{decline_group_group_membership_path(active_invited_group, active_invitation)}"]))).to be_present
    expect(GroupPolicy::Scope.new(user, Group.all).resolve).not_to include(invited_group)
  end

  it "lists only groups with an active membership" do
    other_group_admin = User.create!(name: "Group admin", email: "groups-group_admin@example.com", password: "password123!", password_confirmation: "password123!")
    public_group = Group.create!(lifecycle_status: :active, group_admin: other_group_admin, name: "Public group", group_type: :public_group)
    joined_private = Group.create!(lifecycle_status: :active, group_admin: other_group_admin, name: "Joined private", group_type: :private_group)
    joined_private.group_memberships.create!(user: user, status: :active)
    sign_in user

    get groups_path

    expect(response.body).to include("내 동아리", joined_private.name)
    expect(response.body).not_to include(public_group.name)
  end

  describe "joined group grid and carousel" do
    [ 0, 1, 2, 3, 4, 6, 7, 9, 12, 13 ].each do |count|
      it "keeps the sorted #{count} groups with up to three visible desktop cards" do
        time = Time.zone.parse("2026-10-19 12:00:00")
        groups = count.times.map do |index|
          Group.create!(lifecycle_status: :active, group_admin: user, name: "Sorted club #{index}", group_type: :approval_group, created_at: time)
        end
        sign_in user

        get groups_path

        expect(response).to have_http_status(:ok)
        page = Nokogiri::HTML(response.body)
        grids = page.css("[data-group-grid]")
        carousel = page.at_css("[data-controller='group-carousel']")
        expected_paths = groups.reverse.map { |group| group_path(group) }
        if count.zero?
          expect(grids).to be_empty
          expect(page.text).to include(I18n.t("groups.index.empty_my_groups"))
        elsif count == 1
          expect(grids.size).to eq(1)
          expect(grids.first.css("article h3 a").map { |link| link["href"] }).to eq(expected_paths)
        else
          cards = carousel.css("[data-group-carousel-target='card']")
          expected_pages = expected_paths.each_slice(3).to_a
          expect(cards.size).to eq(count)
          expect(grids.size).to eq(1)
          actual_pages = cards.each_slice(3).map do |page_cards|
            page_cards.map { |card| card.at_css("h3 a")["href"] }
          end
          expect(actual_pages).to eq(expected_pages)
          cards.each_with_index { |card, index| expect(card.key?("hidden")).to eq(index >= 3) }
          expect(cards.reject { |card| card.key?("hidden") }.size).to eq([ count, 3 ].min)
          expect(carousel.at_css("[data-group-carousel-target='controls']").key?("hidden")).to eq(count <= 3)
          expect(carousel.at_css("[data-group-carousel-target='viewport']")["tabindex"]).to eq("0")
          expect(carousel.css("button[aria-controls='my-groups-carousel']").size).to eq(2)
          expect(carousel.at_css("[data-group-carousel-target='previous']").key?("disabled")).to be(true)
          expect(carousel.at_css("[data-group-carousel-target='next']").key?("disabled")).to eq(count <= 3)
          expect(carousel.at_css("[data-group-carousel-target='position']").text.strip).to eq("1 / #{expected_pages.size}")
        end
        expect(carousel).to be_nil if count <= 1
        expect(page.css("[data-group-grid] article h3 a").map { |link| link["href"] }).to eq(expected_paths)
      end
    end

    it "preserves card information, manager-only notices, and batched queries across pages" do
      other_owner = User.create!(name: "Another owner", email: "carousel-owner@example.com", password: "password123!")
      applicant = User.create!(name: "Applicant", email: "carousel-applicant@example.com", password: "password123!")
      time = Time.zone.parse("2026-10-19 12:00:00")
      groups = 9.times.map do |index|
        owner = index == 8 ? other_owner : user
        group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Card club #{index}", group_type: :approval_group, created_at: time - index.minutes)
        group.group_memberships.create!(user:, status: :active) if owner != user
        group
      end
      [ groups.first, groups[6] ].each do |group|
        group.group_memberships.create!(user: other_owner, status: :pending)
        group.group_memberships.create!(user: applicant, status: :pending)
      end
      groups.last.group_memberships.create!(user: applicant, status: :pending)
      sign_in user
      group_queries = 0
      aggregate_queries = 0
      membership_rows = 0
      track_queries = lambda do |_name, _started, _finished, _id, payload|
        group_queries += 1 if payload[:name] == "Group Load"
        if payload[:name] == "GroupMembership Count" && payload[:sql].match?(/\bGROUP BY\b/i)
          aggregate_queries += 1
        end
      end
      track_memberships = lambda do |_name, _started, _finished, _id, payload|
        membership_rows += payload[:record_count] if payload[:class_name] == "GroupMembership"
      end

      ActiveSupport::Notifications.subscribed(track_queries, "sql.active_record") do
        ActiveSupport::Notifications.subscribed(track_memberships, "instantiation.active_record") do
          get groups_path
        end
      end

      expect(response).to have_http_status(:ok)
      expect(group_queries).to eq(1)
      expect(aggregate_queries).to eq(1)
      # Nine memberships for the list, plus the one regular-member preview on the last card.
      expect(membership_rows).to eq(10)
      page = Nokogiri::HTML(response.body)
      carousel_cards = page.css("[data-group-carousel-target='card']")
      [ groups.first, groups[6] ].each do |group|
        card = carousel_cards[groups.index(group)].at_css("article")
        expect(card.at_css("h3").text.strip).to eq(group.name)
        expect(card.at_css("[data-group-type='approval_group']").text.strip).to eq(I18n.t("groups.types.approval_group"))
        expect(card.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
        expect(card.at_css("[data-field='membership-status']").text.strip).to eq(I18n.t("group_memberships.statuses.active"))
        expect(card.at_css("a[href='#{user_path(user)}'] img")["alt"]).to eq(user.name)
        expect(card.at_css("a[href='#{group_members_path(group)}']").text.strip).to eq("가입 승인 대기 2건")
      end
      member_card = page.at_css("[data-controller='group-carousel'] a[href='#{group_path(groups.last)}']").ancestors("article").first
      expect(member_card.at_css("a[href='#{user_path(other_owner)}'] img")["alt"]).to eq(other_owner.name)
      expect(member_card.at_css("a[href='#{group_members_path(groups.last)}']")).to be_nil
      expect(member_card.text).not_to include("가입 승인 대기")
      expect(member_card.at_css("[data-field='active-member-count']").text).to eq(I18n.t("groups.active_member_count", count: 1))
      expect(member_card.css("[data-member-preview] a").map { |link| link["href"] }).to eq([ user_path(user) ])
    end
  end

  describe "member information on group cards" do
    let(:club) { Group.create!(group_admin: user, name: "Member previews", group_type: :approval_group, lifecycle_status: :active) }

    before { sign_in user }

    def card_for(group)
      Nokogiri::HTML(response.body).at_css("[data-group-grid] a[href='#{group_path(group)}']").ancestors("article").first
    end

    [ 0, 1, 2, 3 ].each do |count|
      it "shows #{count} regular members while keeping the administrator separate" do
        group = club
        members = count.times.map do |index|
          member = User.create!(name: "Card member #{index}", email: "card-member-#{index}@example.com", password: "password123!")
          group.group_memberships.create!(user: member, status: :active)
          member
        end

        get groups_path

        expect(response).to have_http_status(:ok)
        card = card_for(group)
        expect(card.at_css("[data-group-members]")["aria-label"]).to eq(I18n.t("groups.group_members_label"))
        expect(card.at_css("[data-field='active-member-count']").text).to eq(I18n.t("groups.active_member_count", count:))
        admin_link = card.at_css("a[href='#{user_path(user)}']")
        expect(admin_link["aria-label"]).to eq(I18n.t("groups.group_admin", name: user.name))
        expect(admin_link.text).to include(user.name)
        expect(admin_link.at_css("img")["alt"]).to eq(user.name)
        preview_links = card.css("[data-member-preview] a")
        expect(preview_links.map { |link| link["href"] }).to eq(members.map { |member| user_path(member) })
        preview_links.zip(members).each do |link, member|
          expect(link["title"]).to eq(member.name)
          expect(link["aria-label"]).to eq(member.name)
          expect(link.at_css("img")["alt"]).to eq(member.name)
        end
        expect(card.at_css("[data-member-preview]")).to be_nil if count.zero?
      end
    end

    it "previews only the first three active regular members by join time and membership ID" do
      group = club
      joined_at = group.created_at + 1.hour
      join_times = [ joined_at + 2.minutes, joined_at + 1.minute, joined_at + 1.minute, joined_at, joined_at + 3.minutes ]
      members = join_times.each_with_index.map do |time, index|
        member = User.create!(name: "Ranked member #{index}", email: "ranked-member-#{index}@example.com", password: "password123!")
        group.group_memberships.create!(user: member, status: :active, created_at: time)
        member
      end
      group.group_memberships.find_by!(user: members[3]).update!(moderation_status: :activity_suspended)
      %i[pending invited].each do |status|
        applicant = User.create!(name: "Excluded #{status}", email: "preview-#{status}@example.com", password: "password123!")
        group.group_memberships.create!(user: applicant, status:, created_at: joined_at - 1.minute)
      end

      get groups_path

      card = card_for(group)
      expect(card.at_css("[data-field='active-member-count']").text).to eq(I18n.t("groups.active_member_count", count: 5))
      links = card.css("[data-member-preview] a")
      expect(links.map { |link| link["href"] }).to eq([ members[3], members[1], members[2] ].map { |member| user_path(member) })
      expect(links.size).to eq(3)
      expect(card.at_css("[data-group-members]").text).not_to include("Excluded")
    end

    it "keeps each group's member counts and profile previews separate" do
      groups = [ club, Group.create!(group_admin: user, name: "Another club", group_type: :private_group, lifecycle_status: :active) ]
      members_by_group_id = groups.each_with_index.to_h do |group, group_index|
        members = (group_index + 1).times.map do |index|
          member = User.create!(name: "Club #{group_index} member #{index}", email: "separate-#{group_index}-#{index}@example.com", password: "password123!")
          group.group_memberships.create!(user: member, status: :active)
          member
        end
        [ group.id, members ]
      end

      get groups_path

      groups.each do |group|
        members = members_by_group_id.fetch(group.id)
        card = card_for(group)
        expect(card.at_css("[data-field='active-member-count']").text).to eq(I18n.t("groups.active_member_count", count: members.size))
        expect(card.css("[data-member-preview] a").map { |link| link["href"] }).to eq(members.map { |member| user_path(member) })
      end
    end

    it "batches counts and avatars across carousel pages and loads at most three previews per group" do
      members = 4.times.map do |index|
        User.create!(name: "Batched member #{index}", email: "batched-member-#{index}@example.com", password: "password123!")
      end
      groups = 7.times.map do |index|
        group = Group.create!(group_admin: user, name: "Batched club #{index}", group_type: :approval_group, lifecycle_status: :active)
        members.each { |member| group.group_memberships.create!(user: member, status: :active) }
        group
      end
      unlisted_group = Group.create!(group_admin: members.last, name: "Unlisted club", group_type: :private_group, lifecycle_status: :active)
      unlisted_group.group_memberships.create!(user: members.first, status: :active)
      query_counts = Hash.new(0)
      membership_rows = 0
      track_queries = lambda do |_name, _started, _finished, _id, payload|
        query_counts[payload[:name]] += 1
      end
      track_memberships = lambda do |_name, _started, _finished, _id, payload|
        membership_rows += payload[:record_count] if payload[:class_name] == "GroupMembership"
      end

      ActiveSupport::Notifications.subscribed(track_queries, "sql.active_record") do
        ActiveSupport::Notifications.subscribed(track_memberships, "instantiation.active_record") do
          get groups_path
        end
      end

      expect(response).to have_http_status(:ok)
      expect(query_counts["Group Load"]).to eq(1)
      expect(query_counts["GroupMembership Load"]).to eq(2)
      expect(query_counts["GroupMembership Count"]).to eq(1)
      expect(query_counts["User Load"]).to be <= 3
      expect(query_counts["ActiveStorage::Attachment Load"]).to be <= 3
      expect(membership_rows).to eq(7 + 7 * 3)
      page = Nokogiri::HTML(response.body)
      expect(page.css("[data-group-carousel-target='card']").size).to eq(7)
      expect(page.at_css("[data-group-carousel-target='position']").text.strip).to eq("1 / 3")
      groups.each do |group|
        card = card_for(group)
        expect(card.at_css("[data-field='active-member-count']").text).to eq(I18n.t("groups.active_member_count", count: 4))
        expect(card.css("[data-member-preview] a").map { |link| link["href"] }).to eq(members.first(3).map { |member| user_path(member) })
      end
      expect(response.body).not_to include(unlisted_group.name)
    end
  end

  describe "pending join request notices" do
    let(:approval_group) { Group.create!(lifecycle_status: :active, group_admin: user, name: "Approval requests", group_type: :approval_group) }
    let(:applicant) { User.create!(name: "First applicant", email: "pending-notice-first@example.com", password: "password123!") }
    let(:second_applicant) { User.create!(name: "Second applicant", email: "pending-notice-second@example.com", password: "password123!") }

    before { sign_in user }

    it "shows the administrator the pending count as a member-management link" do
      approval_group.group_memberships.create!(user: applicant, status: :pending)
      approval_group.group_memberships.create!(user: second_applicant, status: :pending)

      get groups_path

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      card = page.at_css(%(a[href="#{group_path(approval_group)}"])).ancestors("article").first
      expect(card.at_css(%(a[href="#{group_members_path(approval_group)}"])).text.strip).to eq("가입 승인 대기 2건")
      expect(card.at_css("[data-group-type='approval_group']")).to be_present
      expect(card.at_css("[data-field='current-status']")).to be_present
      expect(card.at_css(%(a[href="#{user_path(user)}"]))).to be_present
    end

    it "does not show the pending count to an ordinary member" do
      group = Group.create!(lifecycle_status: :active, group_admin: applicant, name: "Another administrator", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group.group_memberships.create!(user: second_applicant, status: :pending)

      get groups_path

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      card = page.at_css(%(a[href="#{group_path(group)}"])).ancestors("article").first
      expect(card.at_css(%(a[href="#{group_members_path(group)}"]))).to be_nil
      expect(card.text).not_to include("가입 승인 대기")
    end

    it "does not show a notice when only active or invited memberships exist" do
      approval_group.group_memberships.create!(user: applicant, status: :active)
      approval_group.group_memberships.create!(user: second_applicant, status: :invited)

      get groups_path

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(a[href="#{group_path(approval_group)}"]))).to be_present
      expect(page.at_css(%(a[href="#{group_members_path(approval_group)}"]))).to be_nil
      expect(response.body).not_to include("가입 승인 대기")
    end

    it "does not show pending notices for public or private groups" do
      groups = %i[public_group private_group].map do |group_type|
        group = Group.create!(lifecycle_status: :active, group_admin: user, name: "No notice #{group_type}", group_type:)
        group.group_memberships.create!(user: applicant, status: :pending)
        group
      end

      get groups_path

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      groups.each do |group|
        expect(page.at_css(%(a[href="#{group_path(group)}"]))).to be_present
        expect(page.at_css(%(a[href="#{group_members_path(group)}"]))).to be_nil
      end
      expect(response.body).not_to include("가입 승인 대기")
    end

    it "excludes requests after approval, rejection, or cancellation" do
      memberships = 3.times.map do |index|
        requester = User.create!(name: "Resolved applicant #{index}", email: "resolved-applicant-#{index}@example.com", password: "password123!")
        approval_group.group_memberships.create!(user: requester, status: :pending)
      end
      remaining = approval_group.group_memberships.create!(user: applicant, status: :pending)
      approved, rejected, cancelled = memberships

      get groups_path
      expect(response.body).to include("가입 승인 대기 4건")

      patch group_group_membership_path(approval_group, approved)
      expect(approved.reload).to be_active
      delete reject_group_group_membership_path(approval_group, rejected)
      expect(GroupMembership.exists?(rejected.id)).to be(false)
      sign_in cancelled.user
      delete group_group_membership_path(approval_group, cancelled)
      expect(GroupMembership.exists?(cancelled.id)).to be(false)
      sign_in user

      get groups_path

      expect(response).to have_http_status(:ok)
      link = Nokogiri::HTML(response.body).at_css(%(a[href="#{group_members_path(approval_group)}"]))
      expect(link.text.strip).to eq("가입 승인 대기 1건")
      expect(remaining.reload).to be_pending
    end

    it "separates counts for multiple administered groups with one aggregate query" do
      other_group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Second approval group", group_type: :approval_group)
      approval_group.group_memberships.create!(user: applicant, status: :pending)
      approval_group.group_memberships.create!(user: second_applicant, status: :pending)
      other_group.group_memberships.create!(user: applicant, status: :pending)
      aggregate_queries = []
      track_counts = lambda do |_name, _started, _finished, _id, payload|
        if payload[:name] == "GroupMembership Count" && payload[:sql].match?(/\bGROUP BY\b/i)
          aggregate_queries << payload[:sql]
        end
      end

      ActiveSupport::Notifications.subscribed(track_counts, "sql.active_record") do
        get groups_path
      end

      expect(response).to have_http_status(:ok)
      expect(aggregate_queries.size).to eq(1)
      page = Nokogiri::HTML(response.body)
      { approval_group => 2, other_group => 1 }.each do |group, count|
        card = page.at_css(%(a[href="#{group_path(group)}"])).ancestors("article").first
        link = card.at_css(%(a[href="#{group_members_path(group)}"]))
        expect(link.text.strip).to eq("가입 승인 대기 #{count}건")
      end
    end
  end

  it "loads the current user's memberships and active member previews for joined group cards" do
    owner = User.create!(name: "Group owner", email: "membership-list-owner@example.com", password: "password123!")
    other = User.create!(name: "Other member", email: "membership-list-other@example.com", password: "password123!")
    groups = %i[public_group private_group].map do |group_type|
      group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Joined #{group_type}", group_type:)
      group.group_memberships.create!(user:, status: :active)
      group.group_memberships.create!(user: other, status: :pending)
      group
    end
    sign_in user
    membership_rows = 0
    track_memberships = lambda do |_name, _started, _finished, _id, payload|
      membership_rows += payload[:record_count] if payload[:class_name] == "GroupMembership"
    end

    ActiveSupport::Notifications.subscribed(track_memberships, "instantiation.active_record") do
      get groups_path
    end

    expect(response).to have_http_status(:ok)
    expect(membership_rows).to eq(4)
    page = Nokogiri::HTML(response.body)
    groups.each do |group|
      card = page.at_css(%(a[href="#{group_path(group)}"])).ancestors("article").first
      expect(card.at_css("[data-field='membership-status']").text.strip).to eq(I18n.t("group_memberships.statuses.active"))
      expect(card.text).to include(owner.name)
      expect(card.at_css("[data-field='active-member-count']").text.strip).to eq("회원 1명")
      expect(card.css("[data-member-preview] a").map { |link| link["href"] }).to eq([ user_path(user) ])
    end
  end

  it "shows shared group badges and the current admin on three-column group cards" do
    groups = {
      public_group: Group.create!(lifecycle_status: :active, group_admin: user, name: "Public readers", description: "Read together", group_type: :public_group),
      approval_group: Group.create!(lifecycle_status: :active, group_admin: user, name: "Approval readers", group_type: :approval_group),
      private_group: Group.create!(lifecycle_status: :active, group_admin: user, name: "Private readers", group_type: :private_group)
    }
    sign_in user

    get groups_path

    page = Nokogiri::HTML(response.body)
    group_grid = page.css(".grid").find { |node| node["class"].include?("lg:grid-cols-3") }
    expect(group_grid["class"]).to include("grid-cols-1", "md:grid-cols-2")
    {
      public_group: [ "공개 동아리", "bg-sky-100" ],
      approval_group: [ "승인 동아리", "bg-amber-100" ],
      private_group: [ "비공개 동아리", "bg-violet-100" ]
    }.each do |type, (label, color)|
      group = groups.fetch(type)
      card = page.at_css("[data-group-type='#{type}']").ancestors("article").first
      type_badge = card.at_css("[data-group-type='#{type}']")
      status_badge = card.at_css("[data-field='current-status']")

      expect(card.at_css(%(a[href="#{group_path(group)}"])).text.strip).to eq(group.name)
      expect(type_badge.text.strip).to eq(label)
      expect(type_badge["class"]).to include(color)
      expect(status_badge.text.strip).to eq("운영 중")
      expect(status_badge["class"]).to include("bg-emerald-100")
      expect(card.at_css("[data-field='membership-status']")).to be_present
      expect(card.at_css(%(a[href="#{user_path(user)}"]))["aria-label"]).to eq(I18n.t("groups.group_admin", name: user.name))
      admin_link = card.at_css(%(a[href="#{user_path(user)}"] img[alt="#{user.name}"]))
      expect(admin_link).to be_present
      expect(admin_link.parent.text).to include(user.name)
    end
    expect(page.at_css(%(a[href="#{group_path(groups.fetch(:public_group))}"])).ancestors("article").first.text).not_to include("Read together")
  end

  it "shows shared type and current-status badges in the group title card" do
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Detailed readers", description: "Detailed description", group_type: :public_group)
    members = 6.times.map do |index|
      member = User.create!(name: "Preview member #{index}", email: "group-preview-#{index}@example.com", password: "password123!")
      group.group_memberships.create!(user: member, status: :active)
      member
    end
    sign_in user

    get group_path(group)

    title_card = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
    type_badge = title_card.at_css("[data-group-type='public_group']")
    status_badge = title_card.at_css("[data-field='current-status']")
    expect(title_card.at_css("h1").text.strip).to eq(group.name)
    expect(type_badge.text.strip).to eq(I18n.t("groups.types.public_group"))
    expect(type_badge["class"]).to include("bg-sky-100")
    expect(status_badge.text.strip).to eq(I18n.t("groups.current_statuses.active"))
    expect(status_badge["class"]).to include("bg-emerald-100")
    admin_link = title_card.at_css(%(a[data-group-admin-avatar][href="#{user_path(user)}"]))
    expect(admin_link.at_css(%(img[alt="#{user.name}"]))).to be_present
    expect(admin_link["title"]).to eq(I18n.t("groups.group_admin", name: user.name))
    expect(admin_link["aria-label"]).to eq(I18n.t("groups.group_admin", name: user.name))
    expect(title_card.css("[data-group-identity-summary] img").first["alt"]).to eq(user.name)
    expect(title_card.at_css("[data-group-identity-summary]").text).not_to include(user.name)
    preview_links = title_card.css("[data-member-preview] a")
    expect(preview_links.map { |link| link["href"] }).to eq(members.first(5).map { |member| user_path(member) })
    preview_links.zip(members.first(5)).each do |link, member|
      expect(link["title"]).to eq(member.name)
      expect(link["aria-label"]).to eq(member.name)
      expect(link.at_css("img")["alt"]).to eq(member.name)
    end
    expect(title_card.at_css("[data-field='active-member-count']").text.strip).to eq("회원 6명")
    expect(title_card.text).to include("Detailed description")
    expect(title_card.at_css("span.bg-stone-900")).to be_nil
    expect(title_card.at_css(%(a[href="#{manage_group_path(group)}"])).text.strip).to eq("동아리 관리")
    expect(title_card.at_css(%(a[href="#{group_announcements_path(group)}"])).text.strip).to eq(I18n.t("announcements.title"))
    expect(title_card.css(%(a[href="#{manage_group_path(group)}"], a[href="#{group_announcements_path(group)}"])).size).to eq(2)
    [ group_managed_announcements_path(group), group_members_path(group), edit_group_path(group), content_group_path(group) ].each do |path|
      expect(title_card.at_css(%(a[href="#{path}"]))).to be_nil
    end
  end

  it "shows joined group activity in stable reverse chronological order" do
    group_admin = User.create!(name: "Activity admin", email: "groups-activity-admin@example.com", password: "password123!")
    hidden_author = User.create!(name: "Hidden author", email: "groups-hidden-author@example.com", password: "password123!")
    first_group = Group.create!(lifecycle_status: :active, group_admin:, name: "First joined group", group_type: :private_group)
    second_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Second joined group", group_type: :private_group)
    other_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Other public group", group_type: :public_group)
    invited_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Invited group", group_type: :private_group)
    [ first_group, second_group ].each { |group| group.group_memberships.create!(user:, status: :active) }
    invited_group.group_memberships.create!(user:, status: :invited)
    book = Book.create!(title: "GROUP ACTIVITY BOOK", authors_text: "Author")
    older = first_group.jjaeks.create!(user: group_admin, content: "OLDER GROUP ACTIVITY", created_at: 2.hours.ago)
    newer = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], group: second_group, user: group_admin, content: "NEWER GROUP BOOK ACTIVITY", created_at: 1.hour.ago)
    other_group.jjaeks.create!(user: group_admin, content: "OTHER GROUP ACTIVITY")
    first_group.group_memberships.create!(user: hidden_author, status: :active)
    invited_group.jjaeks.create!(user: group_admin, content: "INVITED GROUP ACTIVITY")
    hidden = first_group.jjaeks.create!(user: hidden_author, content: "HIDDEN GROUP ACTIVITY")
    Jjaeks::Hide.new(hidden, actor: group_admin, public_reason: "other").call!
    sign_in user

    get groups_path

    expect(response.body).to include("최근 동아리 소식", newer.content, older.content, book.title, "동아리 관리자에 의해 숨겨진 짹입니다.")
    headings = Nokogiri::HTML(response.body).css("h2").map { |heading| heading.text.strip }
    expect(headings).to include("최근 동아리 소식")
    expect(headings.index(I18n.t("groups.index.my_groups"))).to be < headings.index("최근 동아리 소식")
    expect(response.body.index(newer.content)).to be < response.body.index(older.content)
    expect(response.body).not_to include("OTHER GROUP ACTIVITY", "INVITED GROUP ACTIVITY", hidden.content)
  end

  it "shows separate empty states for memberships and activity" do
    sign_in user

    get groups_path

    expect(response.body).to include("아직 가입한 동아리가 없습니다.", "아직 동아리 활동이 없습니다.")

    group_admin = User.create!(name: "Empty admin", email: "groups-empty-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Empty joined group", group_type: :private_group)
    group.group_memberships.create!(user:, status: :active)

    get groups_path

    expect(response.body).to include(group.name, "아직 동아리 활동이 없습니다.")
    expect(response.body).not_to include("아직 가입한 동아리가 없습니다.")
  end

  it "does not expose a private group to a non-member by direct URL" do
    other_group_admin = User.create!(name: "Group admin", email: "private-group_admin@example.com", password: "password123!", password_confirmation: "password123!")
    private_group = Group.create!(lifecycle_status: :active, group_admin: other_group_admin, name: "Hidden private", group_type: :private_group)
    sign_in user

    get group_path(private_group)

    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
  end

  it "shows a restricted detail for a removed private group member without exposing internal data" do
    group_admin = User.create!(name: "Group admin", email: "removed-private-group-admin@example.com", password: "password123!")
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Removed private", group_type: :private_group)
    membership = private_group.group_memberships.create!(user:, status: :active)

    sign_in group_admin
    delete remove_group_group_membership_path(private_group, membership)

    sign_in user
    get group_path(private_group)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(private_group.name, I18n.t("groups.restricted_content.empty"))
    expect(response.body).not_to include(group_admin.name)

    get group_path(private_group)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(private_group.name)
    expect(response.body).not_to include(group_admin.name)
  end

  it "shows a restricted detail after a private group ban while preserving the ban audit" do
    group_admin = User.create!(name: "Group admin", email: "banned-private-group-admin@example.com", password: "password123!")
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Banned private", group_type: :private_group)
    membership = private_group.group_memberships.create!(user:, status: :active)
    GroupMembershipRemoval.create!(group: private_group, user:, removed_by: group_admin)
    GroupMemberBans::Ban.new(
      membership,
      actor: group_admin,
      public_reason: "MEMBER BAN REASON",
      internal_note: "PRIVATE OPERATIONS NOTE"
    ).call!
    sign_in user

    get group_path(private_group)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("groups.restricted_content.empty"))
    expect(response.body).to include(private_group.name, "MEMBER BAN REASON")
    expect(response.body).not_to include(group_admin.name, "PRIVATE OPERATIONS NOTE")
    expect(private_group.group_member_bans.find_by!(user:).current_ban_action.public_reason).to eq("MEMBER BAN REASON")
    expect(GroupMembershipRemoval.exists?(group: private_group, user:)).to be(false)
  end

  it "shows the restricted detail for banned former members of public and approval groups" do
    group_admin = User.create!(name: "Group admin", email: "banned-visible-group-admin@example.com", password: "password123!")
    public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Banned public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Banned approval", group_type: :approval_group)

    [ public_group, approval_group ].each do |group|
      membership = group.group_memberships.create!(user:, status: :active)
      GroupMemberBans::Ban.new(
        membership,
        actor: group_admin,
        public_reason: "VISIBLE BAN REASON",
        internal_note: "HIDDEN BAN NOTE"
      ).call!
    end
    sign_in user

    [ public_group, approval_group ].each do |group|
      get group_path(group)
      page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("groups.restricted_content.empty"))
      expect(page.at_css("#group-cleanup-heading h1").text).to eq(group.name)
      expect(page.at_css("[data-field='access-reason']").text).to eq("VISIBLE BAN REASON")
      expect(response.body).not_to include(group_admin.name, "HIDDEN BAN NOTE")
      expect(page.at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
      expect(page.at_css(%(form[action="#{group_group_memberships_path(group.id)}"]))).to be_nil
    end
  end

  it "shows an operation suspension reason without internal notes while preserving existing visibility" do
    admin = User.create!(name: "Global admin", email: "group-operation-global@example.com", password: "password123!", global_admin: true)
    group_admin = User.create!(name: "Group admin", email: "group-operation-owner@example.com", password: "password123!")
    groups = %i[public_group approval_group private_group].map do |group_type|
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Suspended #{group_type}", group_type:)
      group.group_memberships.create!(user:, status: :active)
      Groups::SuspendOperation.new(group, actor: admin, public_reason: "other", internal_note: "HIDDEN OPERATION NOTE").call!
      group
    end
    sign_in user

    groups.each do |group|
      get group_path(group)
      expect(response).to have_http_status(:ok)
      title_card = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(title_card.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.suspended"))
      expect(title_card.at_css("[data-field='current-status']")["class"]).to include("bg-red-50")
      expect(response.body).to include(
        "운영 정지",
        "이 동아리는 현재 운영이 정지되었습니다.",
        Group.suspension_reason_label("other")
      )
      expect(response.body).not_to include(">other<")
      expect(response.body).not_to include("HIDDEN OPERATION NOTE")
      expect(response.body).not_to include(I18n.t("groups.actions.update"))
    end

    get groups_path
    groups.each do |group|
      card = Nokogiri::HTML(response.body).css("article").find { |node| node.text.include?(group.name) }
      expect(card.text).to include("운영 정지")
    end

    sign_in admin
    get group_path(groups.last)
    expect(response).to have_http_status(:ok)
  end

  it "hides new participation while suspended and preserves cleanup actions" do
    group_admin = User.create!(name: "Group admin", email: "suspended-actions-admin@example.com", password: "password123!")
    public_group = Group.create!(lifecycle_status: :active, operation_suspended_at: Time.current, group_admin:, name: "Suspended public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, operation_suspended_at: Time.current, group_admin:, name: "Suspended approval", group_type: :approval_group)
    normal_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Operating public", group_type: :public_group)
    sign_in user

    [ public_group, approval_group ].each do |group|
      get group_path(group)
      expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
    end

    get group_path(normal_group)
    expect(response.body).to include("운영 중")
    expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_memberships_path(normal_group)}"]))).to be_present

    active_membership = public_group.group_memberships.create!(user:, status: :active)
    get group_path(public_group)
    expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_membership_path(public_group, active_membership)}"]))).to be_present

    active_membership.destroy!
    pending_membership = approval_group.group_memberships.create!(user:, status: :pending)
    get group_path(approval_group)
    expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_membership_path(approval_group, pending_membership)}"]))).to be_present
  end

  describe "participation buttons" do
    let(:owner) { User.create!(name: "Participation owner", email: "participation-owner@example.com", password: "password123!") }

    { public_group: "join", approval_group: "request" }.each do |group_type, action|
      it "offers #{action} to a nonmember of an active #{group_type}" do
        group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Open #{group_type}", group_type:)
        sign_in user

        get group_path(group)

        expect(response).to have_http_status(:ok)
        form = Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_memberships_path(group)}"]))
        expect(form).to be_present
        expect(form.text.strip).to eq(I18n.t("group_memberships.actions.#{action}"))
      end
    end

    %i[public_group approval_group private_group].each do |group_type|
      it "keeps leaving an active #{group_type} available to an activity-suspended member" do
        group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Member #{group_type}", group_type:)
        membership = group.group_memberships.create!(user:, status: :active, moderation_status: :activity_suspended)
        sign_in user

        get group_path(group)

        expect(response).to have_http_status(:ok)
        page = Nokogiri::HTML(response.body)
        form = page.at_css(%(form[action="#{group_group_membership_path(group, membership)}"]))
        expect(form.text.strip).to eq(I18n.t("group_memberships.actions.leave"))
        expect(form.at_css("input[name='_method']")["value"]).to eq("delete")
        expect(page.css(%(form[action="#{group_group_membership_path(group, membership)}"])).size).to eq(1)
        expect(page.at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
      end
    end

    it "keeps the pending notice and cancellation without offering another application" do
      group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Pending application", group_type: :approval_group)
      membership = group.group_memberships.create!(user:, status: :pending)
      sign_in user

      get group_path(group)

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      form = page.at_css(%(form[action="#{group_group_membership_path(group, membership)}"]))
      expect(form.text.strip).to eq(I18n.t("group_memberships.actions.cancel"))
      expect(form.parent.text).to include(I18n.t("group_memberships.statuses.pending"))
      expect(page.at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
    end

    it "keeps leaving an inactive group available to a member" do
      group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Closed membership", group_type: :private_group)
      membership = group.group_memberships.create!(user:, status: :active)
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in user

      get group_path(group)

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      form = page.at_css(%(form[action="#{group_group_membership_path(group, membership)}"]))
      expect(form.text.strip).to eq(I18n.t("group_memberships.actions.leave"))
      expect(page.at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
    end

    it "does not grant group detail access to an invited private-group user" do
      group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Invitation access", group_type: :private_group)
      group.group_memberships.create!(user:, status: :invited)
      sign_in user

      get group_path(group)

      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
    end

    it "does not offer joining during approval or closure even to an operational investigator" do
      user.update_column(:global_admin, true)
      pending_group = Group.create!(group_admin: owner, name: "Awaiting approval", application_purpose: "Read together")
      closed_group = Group.create!(lifecycle_status: :active, group_admin: owner, name: "Closed group")
      closed_group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in user

      [ pending_group, closed_group ].each do |group|
        get group_path(group)

        expect(response).to have_http_status(:ok)
        expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{group_group_memberships_path(group)}"]))).to be_nil
      end
    end
  end

  it "blocks group settings, lifecycle closure, and admin transfer while operation is suspended" do
    admin = User.create!(name: "Global admin", email: "group-operation-mutation-admin@example.com", password: "password123!", global_admin: true)
    group_admin = User.create!(name: "Group admin", email: "group-operation-mutation-owner@example.com", password: "password123!")
    replacement = User.create!(name: "Replacement", email: "group-operation-replacement@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Original name", group_type: :public_group)
    group.group_memberships.create!(user: replacement, status: :active)
    Groups::SuspendOperation.new(group, actor: admin, public_reason: "other").call!
    sign_in group_admin

    patch group_path(group), params: { group: { name: "Changed" } }
    get new_group_closure_path(group)
    expect(response).to redirect_to(root_path)
    post group_closures_path(group), params: { group: { closure_reason: "Closed" } }
    get edit_group_path(group)
    expect(response).to redirect_to(root_path)
    get group_members_path(group)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil
    get new_group_admin_transfer_request_path(group)
    expect(response).to redirect_to(groups_path)
    expect do
      post group_admin_transfer_requests_path(group), params: { target_id: replacement.id, expected_admin_id: group_admin.id,
        expected_admin_transfer_version: group.admin_transfer_version }
    end.not_to change(GroupAdminTransferRequest, :count)
    expect(response).to redirect_to(groups_path)

    expect(group.reload).to have_attributes(name: "Original name", lifecycle_status: "active", group_admin: group_admin)
  end

  it "shows a restricted private group detail after the member leaves" do
    group_admin = User.create!(name: "Group admin", email: "left-private-group-admin@example.com", password: "password123!")
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Left private", group_type: :private_group)
    membership = private_group.group_memberships.create!(user:, status: :active)

    sign_in user
    delete group_group_membership_path(private_group, membership)
    expect(GroupMembershipRemoval.where(group: private_group, user:)).to be_empty
    get group_path(private_group)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(
      private_group.name,
      I18n.t("groups.restricted_content.empty")
    )
    expect(response.body).not_to include(group_admin.name)
  end

  it "keeps a nonexistent group indistinguishable from an unauthorized group" do
    sign_in user

    get group_path(Group.maximum(:id).to_i + 1)

    expect(response).to redirect_to(groups_path)
    expect(flash[:alert]).to eq(I18n.t("groups.alerts.not_found_or_inaccessible"))
  end

  it "keeps public and approval group details visible after membership ends" do
    group_admin = User.create!(name: "Group admin", email: "visible-former-group-admin@example.com", password: "password123!")
    public_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Former public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Former approval", group_type: :approval_group)
    public_membership = public_group.group_memberships.create!(user:, status: :active)
    approval_membership = approval_group.group_memberships.create!(user:, status: :active)
    public_membership.destroy!
    approval_membership.destroy!
    sign_in user

    get group_path(public_group)
    expect(response).to have_http_status(:ok)
    get group_path(approval_group)
    expect(response).to have_http_status(:ok)
  end

  it "lets a global admin inspect jjaeks in a private group without membership" do
    global_admin = User.create!(name: "Global admin", email: "private-group-global-admin@example.com", password: "password123!", global_admin: true)
    group_admin = User.create!(name: "Group admin", email: "private-content-group-admin@example.com", password: "password123!")
    private_group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private investigation", group_type: :private_group)
    jjaek = group_admin.jjaeks.create!(group: private_group, content: "PRIVATE GROUP INVESTIGATION CONTENT")
    sign_in global_admin

    get group_path(private_group)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(jjaek.content)
  end

  it "shows only the current activity suspension public reason to the affected member" do
    group_admin = User.create!(name: "Group admin", email: "activity-reason-admin@example.com", password: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Activity reason", group_type: :private_group)
    membership = group.group_memberships.create!(user:, status: :active, moderation_status: :activity_suspended)
    ModerationAction.create!(
      target: membership,
      actor: group_admin,
      action_type: :suspend_activity,
      public_reason: "MEMBER_VISIBLE_REASON",
      internal_note: "OPERATIONS_ONLY_NOTE"
    )
    sign_in user

    get group_path(group)

    expect(response.body).to include("동아리 활동 정지", "공개 사유: MEMBER_VISIBLE_REASON")
    expect(response.body).not_to include("OPERATIONS_ONLY_NOTE")

    GroupMemberships::RestoreActivity.new(
      membership,
      expected_action_id: membership.current_activity_suspension_action&.id,
      actor: group_admin,
      public_reason: "Resolved"
    ).call!
    get group_path(group)
    expect(response.body).not_to include("동아리 활동 정지", "MEMBER_VISIBLE_REASON", "OPERATIONS_ONLY_NOTE")
  end

  it "does not expose application or closure details on general group screens" do
    other_group_admin = User.create!(name: "Group admin", email: "private-details-group_admin@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: other_group_admin, name: "Public details", group_type: :public_group, application_purpose: "ADMIN PURPOSE", closure_reason: "GROUP ADMIN CLOSURE")
    sign_in user

    get groups_path
    expect(response.body).not_to include("ADMIN PURPOSE", "GROUP ADMIN CLOSURE")

    get group_path(group)
    expect(response.body).not_to include("ADMIN PURPOSE", "GROUP ADMIN CLOSURE")
  end


  it "keeps sent invitation management on private group members without a new invitation form" do
    invitee = User.create!(name: "Invitee", email: "invite-form-user@example.com", password: "password123!", password_confirmation: "password123!")
    group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Private invitations", group_type: :private_group)
    sign_in user

    get group_members_path(group)
    page = Nokogiri::HTML(response.body)
    expect(page.text).to include(I18n.t("groups.invitations.sent_title"))
    expect(page.at_css(%(form[action="#{invite_group_group_memberships_path(group)}"]))).to be_nil
    expect(page.at_css("select[name='user_id']")).to be_nil
    expect(page.text).not_to include(invitee.name)

    group.group_memberships.create!(user: invitee, status: :active)
    sign_in invitee
    get group_members_path(group)
    expect(response).to redirect_to(root_path)
  end

  describe "member management" do
    let(:group) { Group.create!(lifecycle_status: :active, group_admin: user, name: "Managed members", group_type: :approval_group) }
    let!(:member) { User.create!(name: "Active member", email: "managed-active@example.com", password: "password123!") }

    before do
      group.group_memberships.create!(user: member, status: :active)
    end

    it "allows the group admin and global admin but blocks members and non-members" do
      pending_user = User.create!(name: "Pending member", email: "managed-pending@example.com", password: "password123!")
      pending_membership = group.group_memberships.create!(user: pending_user, status: :pending)
      sign_in user
      get group_members_path(group)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("회원 관리", member.name, pending_user.name, "가입 승인 대기")
      expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{remove_group_group_membership_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_present

      global_admin = User.create!(name: "Global admin", email: "members-global-admin@example.com", password: "password123!", global_admin: true)
      sign_in global_admin
      get group_members_path(group)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(member.name, pending_user.name, "회원 운영 이력")
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(form[action="#{remove_group_group_membership_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_nil
      expect(page.at_css(%(form[action="#{group_group_membership_path(group, pending_membership)}"]))).to be_nil
      expect(page.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil
      expect(page.at_css(%(a[href="#{new_group_group_membership_activity_suspension_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_nil
      expect(page.at_css(%(a[href="#{new_group_group_membership_member_ban_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_nil

      private_group = Group.create!(lifecycle_status: :active, group_admin: user, name: "Private members", group_type: :private_group)
      private_group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      get group_members_path(private_group)
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{invite_group_group_memberships_path(private_group)}"]))).to be_nil

      pending_group = Group.create!(group_admin: user, name: "Pending members", group_type: :public_group, application_purpose: "Pending")
      get group_members_path(pending_group)
      expect(response).to have_http_status(:ok)

      sign_in member
      get group_members_path(group)
      expect(response).to redirect_to(root_path)

      outsider = User.create!(name: "Outsider", email: "members-outsider@example.com", password: "password123!")
      sign_in outsider
      get group_members_path(group)
      expect(response).to redirect_to(root_path)
    end

    it "shows group identity and compact member actions without repeated descriptions" do
      sign_in user

      get group_members_path(group)

      page = Nokogiri::HTML(response.body)
      header = page.at_css("main header")
      admin_row = page.at_css("#group_membership_#{group.group_memberships.find_by!(user: user).id}")
      member_row = page.at_css("#group_membership_#{group.group_memberships.find_by!(user: member).id}")

      expect(header.at_css("h1").text).to eq(group.name)
      expect(header.text).to include("회원 관리", "승인 동아리", "운영 중")
      expect(page.css("main [data-membership-role='admin']").size).to eq(1)
      expect(header.at_css("[data-group-type='approval_group']")["class"]).to include("bg-amber-100")
      expect(header.at_css("[data-field='current-status']")["class"]).to include("bg-emerald-100")
      expect(page.at_css(%(main a[data-back-link="true"][href="#{group_path(group)}"])).text.strip).to eq("돌아가기")
      expect(page.css(%(a[href="#{group_path(group)}"])).one?).to be(true)
      expect(admin_row.at_css(%(img[alt="#{user.name}"]))).to be_present
      expect(admin_row.text).to include(user.name)
      expect(admin_row.at_css("[data-membership-role='admin']").text.strip).to eq("동아리 관리자")
      expect(admin_row.at_css("[data-membership-role='admin']")["class"]).to include("bg-sky-100")
      expect(admin_row.at_css("[data-activity-status='normal']")["class"]).to include("bg-emerald-100")
      expect(admin_row.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil
      expect(admin_row.at_css("[data-member-management]")).to be_nil
      expect(member_row.at_css(%(img[alt="#{member.name}"]))).to be_present
      expect(member_row.at_css("[data-membership-role='member']").text.strip).to eq("회원")
      expect(member_row.at_css("[data-membership-role='member']")["class"]).to include("bg-stone-100")
      expect(member_row.at_css("[data-activity-status='normal']").text.strip).to eq("정상 활동")
      expect(member_row.text).to include("활동 정지", "내보내기", "동아리 이용 제한")
      expect(member_row.at_css(%(a[href="#{new_group_group_membership_activity_suspension_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_present
      expect(member_row.at_css(%(form[action="#{remove_group_group_membership_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_present
      expect(member_row.at_css(%(a[href="#{new_group_group_membership_member_ban_path(group, group.group_memberships.find_by!(user: member))}"]))).to be_present
      expect(page.css("h2").map(&:text)).not_to include("동아리 관리자")
      expect(page.text).not_to include("회원 자격은 유지하고 동아리 활동만 정지합니다.", "동아리에서 내보냅니다. 다시 가입할 수 있습니다.")
    end

    it "keeps the current admin first and preserves the other members' signup order" do
      admin_membership = group.group_memberships.find_by!(user:)
      older_membership = group.group_memberships.find_by!(user: member)
      newer_member = User.create!(name: "Newer member", email: "managed-newer@example.com", password: "password123!")
      newer_membership = group.group_memberships.create!(user: newer_member, status: :active, created_at: 1.day.ago)
      older_membership.update!(created_at: 2.days.ago)
      sign_in user

      get group_members_path(group)

      rows = Nokogiri::HTML(response.body).css("#current-members > [id]")
      expected_ids = [ admin_membership, older_membership, newer_membership ].map do |membership|
        "group_membership_#{membership.id}"
      end
      expect(rows.map { |row| row["id"] }).to eq(expected_ids)
      expect(rows.first.at_css("[data-membership-role='admin']")).to be_present
      expect(rows.first.at_css("[data-member-management]")).to be_nil
      expect(rows.first.at_css(%(a[href="#{new_group_admin_transfer_request_path(group)}"]))).to be_nil
    end

    it "uses admin return navigation only for a global admin with admin context" do
      global_admin = User.create!(name: "Global admin", email: "members-navigation-admin@example.com", password: "password123!", global_admin: true)
      sign_in global_admin

      get group_members_path(group, context: "admin")

      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(main a[data-back-link="true"][href="#{admin_groups_path}"])).text.strip).to eq("동아리 관리로")
      expect(page.at_css(%(#admin_group_identity a[href="#{group_path(group)}"])).text.strip).to eq(group.name)
      expect(page.at_css("nav[aria-label='운영 관리'] a[href='#{admin_groups_path}'][aria-current='page']")).to be_present
      identity = page.at_css("#admin_group_identity")
      expect(identity.at_css("h1").text).to eq(group.name)
      expect(identity.at_css("[data-group-color]")["style"]).to include(group.brand_color_hex)
      expect(identity.at_css("[data-group-admin-avatar]").text.strip).to eq(group.group_admin.name)
      expect(identity.at_css("[data-member-preview]")).to be_nil
      expect(identity.css("[data-field='title-actions'] a").map { |link| [ link.text.strip, link["href"] ] }).to eq(
        [ [ "상세", admin_group_path(group) ], [ "활동", content_admin_group_path(group) ] ]
      )
      expect(page.at_css("#current-members")).to be_present

      sign_in user
      get group_members_path(group, context: "admin")

      member_page = Nokogiri::HTML(response.body)
      expect(member_page.at_css(%(main a[data-back-link="true"][href="#{group_path(group)}"])).text.strip).to eq("돌아가기")
      expect(member_page.at_css(%(a[href="#{admin_groups_path}"]))).to be_nil
      expect(member_page.at_css("#admin_group_identity, nav[aria-label='운영 관리']")).to be_nil
      expect(member_page.at_css("a[href='#{admin_group_path(group)}'], a[href='#{content_admin_group_path(group)}']")).to be_nil
    end

    it "hides empty pending and ban sections" do
      sign_in user

      get group_members_path(group)

      page = Nokogiri::HTML(response.body)
      expect(page.css("h2").map(&:text)).not_to include("가입 승인 대기", "이용 제한 사용자")
      expect(page.text).not_to include("대기 중인 가입 요청이 없습니다.", "현재 이용이 제한된 사용자가 없습니다.")
    end

    it "shows the operation suspension as the current group status" do
      group.update!(operation_suspended_at: Time.current)
      sign_in user

      get group_members_path(group)

      header = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(header.text).to include(group.name, "승인 동아리", "운영 정지")
      expect(header.text).not_to include("운영 중")
    end

    it "shows pending approval actions and the current ban reason with an unban link" do
      pending_user = User.create!(name: "Pending member", email: "pending-ui@example.com", password: "password123!")
      banned_user = User.create!(name: "Banned member", email: "banned-ui@example.com", password: "password123!")
      pending_membership = group.group_memberships.create!(user: pending_user, status: :pending)
      banned_membership = group.group_memberships.create!(user: banned_user, status: :active)
      GroupMemberBans::Ban.new(banned_membership, actor: user, public_reason: "Current ban reason").call!
      ban = group.group_member_bans.find_by!(user: banned_user)
      sign_in user

      get group_members_path(group)

      page = Nokogiri::HTML(response.body)
      expect(page.css("h2").map(&:text)).to include("가입 승인 대기", "이용 제한 사용자")
      expect(page.at_css(%(img[alt="#{pending_user.name}"]))).to be_present
      expect(page.at_css("[data-membership-status='pending']")["class"]).to include("bg-amber-100")
      expect(page.at_css(%(form[action="#{group_group_membership_path(group, pending_membership)}"]))).to be_present
      expect(page.at_css(%(form[action="#{reject_group_group_membership_path(group, pending_membership)}"]))).to be_present
      ban_row = page.at_css("#group_member_ban_#{ban.id}")
      expect(ban_row.at_css(%(img[alt="#{banned_user.name}"]))).to be_present
      expect(ban_row.text).to include("동아리 이용 제한", "Current ban reason")
      expect(ban_row.at_css("[data-restriction-status='banned']")["class"]).to include("bg-red-50")
      expect(ban_row.element_children.first.at_css(%(a[data-member-action="unban_from_group"][href="#{new_group_group_member_ban_restoration_path(group, ban)}"]))).to be_present
    end

    it "shows a suspended member's current reason and restore action" do
      membership = group.group_memberships.find_by!(user: member)
      GroupMemberships::SuspendActivity.new(membership, actor: user, public_reason: "Current suspension reason").call!
      sign_in user

      get group_members_path(group)

      member_row = Nokogiri::HTML(response.body).at_css("#group_membership_#{membership.id}")
      expect(member_row.text).to include("활동 정지", "공개 사유", "Current suspension reason")
      expect(member_row.at_css("[data-activity-status='activity_suspended']")["class"]).to include("bg-red-50")
      expect(member_row.at_css(%(a[href="#{new_group_group_membership_activity_restoration_path(group, membership)}"]))).to be_present
      expect(member_row.at_css(%(a[href="#{new_group_group_membership_activity_suspension_path(group, membership)}"]))).to be_nil
    end

    it "keeps membership management off the group detail" do
      sign_in user
      get group_path(group)

      page = Nokogiri::HTML(response.body)
      membership = group.group_memberships.find_by!(user: member)

      expect(page.at_css(%(a[href="#{manage_group_path(group)}"]))).to be_present
      expect(page.at_css(%(a[href="#{group_members_path(group)}"]))).to be_nil
      expect(
        page.at_css(%([data-member-preview] a[href="#{user_path(member)}"] img[alt="#{member.name}"]))
      ).to be_present
      expect(page.at_css("#group_membership_#{membership.id}")).to be_nil
      expect(response.body).not_to include("가입 요청", "활동 회원")
    end
  end


  describe "group_admin management" do
    let(:group) { Group.create!(lifecycle_status: :active, group_admin: user, name: "Original", description: "Before", group_type: :approval_group) }

    it "lets the group_admin edit name and description without changing group type" do
      sign_in user

      get edit_group_path(group)
      expect(response).to have_http_status(:ok)
      title_card = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(title_card.at_css("[data-group-type='approval_group']").text.strip).to eq(I18n.t("groups.types.approval_group"))
      expect(title_card.at_css("[data-group-type='approval_group']")["class"]).to include("bg-amber-100")
      expect(title_card.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
      expect(title_card.at_css("[data-field='current-status']")["class"]).to include("bg-emerald-100")

      patch group_path(group), params: { group: { name: "Updated", description: "After", group_type: "private_group" } }

      expect(response).to redirect_to(group_path(group.reload))
      expect(group.reload).to have_attributes(name: "Updated", description: "After", group_type: "approval_group")
    end

    it "lets a pending group_admin view and update the application purpose only in management" do
      pending_group = Group.create!(group_admin: user, name: "Pending management", group_type: :public_group, application_purpose: "Initial purpose")
      opening_event = pending_group.lifecycle_events.create!(actor: user, event_type: :opening_requested, detail: "Initial purpose")
      sign_in user

      get group_path(pending_group)
      expect(response.body).not_to include("Initial purpose")
      expect(response.body).to include("동아리 관리")
      pending_title_card = Nokogiri::HTML(response.body).at_css("h1").ancestors("section").first
      expect(pending_title_card.at_css(%(a[href="#{content_group_path(pending_group)}"]))).to be_nil

      get manage_group_path(pending_group)
      expect(response).to redirect_to(group_members_path(pending_group))
      follow_redirect!
      management_links = Nokogiri::HTML(response.body).css("main nav[aria-label='동아리 관리'] a").map { |link| link["href"] }
      expect(management_links).to eq([ group_members_path(pending_group), edit_group_path(pending_group) ])

      get edit_group_path(pending_group)
      page = Nokogiri::HTML(response.body)
      title_card = page.at_css("h1").ancestors("section").first
      expect(title_card.at_css("[data-group-type='public_group']").text.strip).to eq(I18n.t("groups.types.public_group"))
      expect(title_card.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.pending_approval"))
      expect(title_card.at_css("[data-field='current-status']")["class"]).to include("bg-amber-100")
      opening_card = page.at_css("#group_operation_history [data-history-entry='opening_requested']")
      expect(response.body).to include("승인 대기", "Initial purpose")
      expect(opening_card.text).to include("신청", I18n.l(opening_event.created_at, format: :short))
      expect(opening_card.text).not_to include("승인")
      expect(opening_card.text).to include("개설 목적", "Initial purpose")
      expect(page.at_css('textarea[name="group[application_purpose]"]')).to be_present

      patch group_path(pending_group), params: { group: { name: pending_group.name, application_purpose: "Updated purpose" } }
      expect(pending_group.reload.application_purpose).to eq("Updated purpose")
      expect(opening_event.reload.detail).to eq("Updated purpose")
      expect(pending_group.lifecycle_events.count).to eq(1)

      pending_group.active!
      pending_group.lifecycle_events.create!(actor: user, event_type: :opening_approved)
      get edit_group_path(pending_group)
      page = Nokogiri::HTML(response.body)
      opening_request_entry = page.at_css("#group_operation_history [data-history-entry='opening_requested']")
      opening_approval_entry = page.at_css("#group_operation_history [data-history-entry='opening_approved']")
      expect(opening_request_entry.text).to include("개설 신청", "개설 목적", "Updated purpose")
      expect(opening_approval_entry.at_css("h3").text).to eq("개설 승인")
      expect(opening_approval_entry.text).not_to include("개설 목적")
    end

    it "renders edit with 422 when validation fails" do
      sign_in user

      patch group_path(group), params: { group: { name: "", description: "After" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).not_to include("동아리 종류")
    end

    it "blocks a non-group_admin from edit and update" do
      group.group_memberships.create!(user: other_user = User.create!(name: "Member", email: "group-edit-member@example.com", password: "password123!", password_confirmation: "password123!"), status: :active)
      sign_in other_user

      get edit_group_path(group)
      expect(response).to redirect_to(root_path)

      patch group_path(group), params: { group: { name: "Hijacked" } }
      expect(response).to redirect_to(root_path)
      expect(group.reload.name).to eq("Original")
    end

    it "opens club management only for the current administrator and highlights each existing tool" do
      member = User.create!(name: "Listed member", email: "listed-member@example.com", password: "password123!", password_confirmation: "password123!")
      membership = group.group_memberships.create!(user: member, status: :active)

      sign_in user

      get group_path(group)
      page = Nokogiri::HTML(response.body)

      expect(page.at_css(%(a[href="#{manage_group_path(group)}"]))).to be_present
      expect(response.body).not_to include("회원 관리")
      expect(
        page.at_css(%([data-member-preview] a[href="#{user_path(member)}"] img[alt="#{member.name}"]))
      ).to be_present
      expect(page.at_css("#group_membership_#{membership.id}")).to be_nil
      expect(response.body).not_to include("활동 회원")
      expect(response.body).not_to include("동아리 운영 종료", "재운영 요청")
      expect(response.body).not_to include("운영 이력")
      expect(response.body).not_to include("내보내기")

      get manage_group_path(group)
      expect(response).to redirect_to(group_managed_announcements_path(group))
      destinations = [
        group_managed_announcements_path(group), group_members_path(group), content_group_path(group), edit_group_path(group)
      ]
      destinations.each do |path|
        get path
        expect(response).to have_http_status(:ok)
        nav = Nokogiri::HTML(response.body).at_css("main nav[aria-label='동아리 관리']")
        expect(nav.css("a").map { |link| link["href"] }).to eq(destinations)
        expect(nav.css("a[aria-current='page']").map { |link| link["href"] }).to eq([ path ])
      end

      sign_in member
      get group_path(group)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css(%(a[href="#{manage_group_path(group)}"]))).to be_nil
      expect(page.at_css(%(a[href="#{edit_group_path(group)}"]))).to be_nil
      expect(page.at_css(%(a[href="#{content_group_path(group)}"]))).to be_nil
      expect(response.body).not_to include("회원 관리", "내보내기")
      get manage_group_path(group)
      expect(response).to redirect_to(root_path)

      platform_admin = User.create!(name: "Platform admin", email: "club-home-platform@example.com", password: "password123!", global_admin: true)
      sign_in platform_admin
      get manage_group_path(group)
      expect(response).to redirect_to(root_path)

      group.transfer_admin_to!(member, by: user)
      sign_in user
      get manage_group_path(group)
      expect(response).to redirect_to(root_path)
      sign_in member
      get manage_group_path(group)
      expect(response).to redirect_to(group_managed_announcements_path(group))
    end

    it "shows the allowed management pages during an operation suspension" do
      group.update!(operation_suspended_at: Time.current)
      sign_in user

      get manage_group_path(group)
      expect(response).to redirect_to(group_members_path(group))
      follow_redirect!
      links = Nokogiri::HTML(response.body).css("main nav[aria-label='동아리 관리'] a").map { |link| link["href"] }
      expect(links).to eq([ group_members_path(group), content_group_path(group) ])
    end

    it "lets only the group_admin close an active group and request reactivation" do
      member = User.create!(name: "Member", email: "lifecycle-member@example.com", password: "password123!", password_confirmation: "password123!")
      group.group_memberships.create!(user: member, status: :active)
      jjaek = user.jjaeks.create!(group: group, content: "Existing group content")
      sign_in member

      get new_group_closure_path(group)
      expect(response).to redirect_to(root_path)
      post group_closures_path(group)
      expect(response).to redirect_to(root_path)
      expect(group.reload).to be_active

      sign_in user
      get edit_group_path(group)
      edit_page = Nokogiri::HTML(response.body)
      expect(edit_page.at_css(%(a[href="#{new_group_closure_path(group)}"]))).to be_present
      expect(edit_page.at_css(%(form[action="#{group_closures_path(group)}"]))).to be_nil

      get new_group_closure_path(group)
      close_page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      close_context = close_page.at_css("[data-group-action-context]")
      expect(close_context.text).to include(group.name, "동아리 관리자", user.name)
      expect(close_context.at_css(%(img[alt="#{user.name}"]))).to be_present
      expect(close_context.at_css("[data-group-type='approval_group']").text.strip).to eq(I18n.t("groups.types.approval_group"))
      expect(close_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
      expect(close_context.at_css("[data-field='current-status']")["class"]).to include("bg-emerald-100")
      expect(close_page.at_css(%(form[action="#{group_closures_path(group)}"] textarea[name="group[closure_reason]"]))).to be_present

      post group_closures_path(group), params: { group: { closure_reason: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(group.reload).to be_active
      expect(group.closure_reason).to be_nil
      expect(group.closed_at).to be_nil

      invalid_reason = "a" * 501
      post group_closures_path(group), params: { group: { closure_reason: invalid_reason } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(invalid_reason)
      expect(group.reload).to be_active

      expect {
        post group_closures_path(group), params: { group: { closure_reason: "The reading program finished" } }
      }.not_to change(Group, :count)
      expect(group.reload).to be_inactive
      expect(group.closure_reason).to eq("The reading program finished")
      expect(group.closed_at).to be_present
      expect(group.group_memberships.count).to eq(2)
      expect(group.jjaeks).to contain_exactly(jjaek)
      first_close = group.lifecycle_events.operations_closed.sole
      expect(first_close.actor).to eq(user)
      expect(first_close.detail).to eq("The reading program finished")

      get edit_group_path(group)
      expect(response.body).to include("운영 종료", "종료", "재운영 요청", "운영 이력")
      expect(response.body).to include("The reading program finished", "운영 종료 사유")

      get group_path(group)
      expect(response.body).not_to include("운영 이력", "The reading program finished")

      closed_at = group.closed_at
      sign_in member
      get new_group_reactivation_request_path(group)
      expect(response).to redirect_to(root_path)

      sign_in user
      get new_group_reactivation_request_path(group)
      reactivation_page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      reactivation_context = reactivation_page.at_css("[data-group-action-context]")
      expect(reactivation_context.text).to include(group.name, "동아리 관리자", user.name)
      expect(reactivation_context.at_css(%(img[alt="#{user.name}"]))).to be_present
      expect(reactivation_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.inactive"))
      expect(reactivation_context.at_css("[data-field='current-status']")["class"]).to include("bg-stone-200")
      expect(response.body).to include("The reading program finished")
      expect(reactivation_page.at_css(%(form[action="#{group_reactivation_requests_path(group)}"]))).to be_present

      post group_reactivation_requests_path(group)
      expect(group.reload).to be_pending_approval
      expect(group.closure_reason).to eq("The reading program finished")
      expect(group.closed_at).to eq(closed_at)
      expect(group.group_memberships.count).to eq(2)
      expect(group.jjaeks).to contain_exactly(jjaek)
      expect(group.lifecycle_events.reactivation_requested.sole.actor).to eq(user)

      get edit_group_path(group)
      status_badge = Nokogiri::HTML(response.body).at_css("[data-field='current-status']")
      expect(status_badge.text.strip).to eq(I18n.t("groups.current_statuses.reactivation_pending"))
      expect(status_badge["class"]).to include("bg-amber-100")

      group.active!
      get edit_group_path(group)
      expect(response.body).to include("The reading program finished")
      lifecycle_history =
        Nokogiri::HTML(response.body).css("section").find do |section|
          section.at_css("h2")&.text&.strip == "운영 이력"
        end

      expect(lifecycle_history).to be_present
      expect(lifecycle_history.text).to include("운영 종료 사유", "The reading program finished")

      get new_group_closure_path(group)
      closure_reason_field =
        Nokogiri::HTML(response.body).at_css('textarea[name="group[closure_reason]"]')

      expect(closure_reason_field).to be_present
      expect(closure_reason_field.text).to be_blank
    end

    it "shows lifecycle and public platform operation events newest first on both screens" do
      platform_admin = User.create!(
        name: "Platform history admin",
        email: "platform-history-admin@example.com",
        password: "password123!",
        global_admin: true
      )
      base_time = Time.zone.local(2026, 1, 1, 12)
      group.lifecycle_events.create!(
        actor: user,
        event_type: :opening_requested,
        detail: "Opening purpose",
        created_at: base_time
      )
      group.lifecycle_events.create!(
        actor: platform_admin,
        event_type: :opening_approved,
        created_at: base_time + 30.minutes
      )
      suspension = ModerationAction.create!(
        target: group,
        actor: platform_admin,
        action_type: :suspend_group_operation,
        public_reason: "other",
        internal_note: "ADMIN_ONLY_SUSPEND_NOTE",
        created_at: base_time + 1.hour
      )
      group.lifecycle_events.create!(
        actor: user,
        event_type: :operations_closed,
        detail: "Season completed",
        created_at: base_time + 2.hours
      )
      ModerationAction.create!(
        target: group,
        actor: platform_admin,
        action_type: :restore_group_operation,
        public_reason: "Restriction lifted",
        internal_note: "ADMIN_ONLY_RESTORE_NOTE",
        reversal_of: suspension,
        created_at: base_time + 2.hours
      )
      group.lifecycle_events.create!(
        actor: user,
        event_type: :reactivation_requested,
        created_at: base_time + 3.hours
      )
      group.lifecycle_events.create!(
        actor: platform_admin,
        event_type: :reactivation_approved,
        created_at: base_time + 4.hours
      )
      sign_in user

      get edit_group_path(group)

      page = Nokogiri::HTML(response.body)
      history = page.at_css("#group_operation_history")
      entries = history.css("[data-history-entry]")
      expect(entries.map { |entry| entry["data-history-entry"] }).to eq(
        %w[reactivation_approved reactivation_requested restore_group_operation operations_closed suspend_group_operation opening_approved opening_requested]
      )
      expect(entries.map { |entry| entry["data-history-kind"] }).to eq(
        %w[lifecycle lifecycle platform lifecycle platform lifecycle lifecycle]
      )
      expect(entries.select { |entry| entry["class"].split.include?("bg-amber-50") }.map { |entry| entry["data-history-entry"] }).to eq(
        %w[restore_group_operation suspend_group_operation]
      )

      opening_request_entry = entries.find { |entry| entry["data-history-entry"] == "opening_requested" }
      opening_approval_entry = entries.find { |entry| entry["data-history-entry"] == "opening_approved" }
      closure_entry = entries.find { |entry| entry["data-history-entry"] == "operations_closed" }
      reactivation_request_entry = entries.find { |entry| entry["data-history-entry"] == "reactivation_requested" }
      reactivation_approval_entry = entries.find { |entry| entry["data-history-entry"] == "reactivation_approved" }

      expect(opening_request_entry.text.squish).to include("개설 신청", "동아리 관리자 #{user.name}", "개설 목적", "Opening purpose")
      expect(opening_approval_entry.at_css("h3").text).to eq("개설 승인")
      expect(opening_approval_entry["class"].split).to include("border-stone-200", "bg-white")
      expect(opening_approval_entry.text.squish).to include("시스템 관리자 #{platform_admin.name}")
      expect(opening_approval_entry.text).not_to include("개설 목적", "Opening purpose")
      expect(closure_entry.at_css("h3").text).to eq("운영 종료")
      expect(closure_entry.text.squish).to include("동아리 관리자 #{user.name}", "운영 종료 사유")
      expect(reactivation_request_entry.text.squish).to include("재운영 신청", "동아리 관리자 #{user.name}")
      expect(reactivation_approval_entry.text.squish).to include("재운영 승인", "시스템 관리자 #{platform_admin.name}")
      expect(history.text.squish).to include(
        "개설 신청",
        "Opening purpose",
        "운영 정지",
        "기타 운영 정책 위반",
        "운영 종료",
        "Season completed",
        "운영 복구",
        "Restriction lifted",
        "재운영 신청",
        "동아리 관리자 #{user.name}",
        "시스템 관리자 #{platform_admin.name}"
      )
      expect(history.text).not_to include(
        "ADMIN_ONLY_SUSPEND_NOTE",
        "ADMIN_ONLY_RESTORE_NOTE",
        "내부 운영 메모"
      )
      expect(closure_entry.text).to include("Season completed")
      expect(page.at_css("a[href='#{new_admin_group_operation_suspension_path(group)}']")).to be_nil
      expect(page.at_css("a[href='#{new_admin_group_operation_restoration_path(group)}']")).to be_nil

      history_signatures = lambda do |cards|
        cards.map do |entry|
          expect(entry.text).not_to include("운영 관리")
          [ entry["data-history-entry"], entry["class"], entry.at_css("h3").text, entry.at_css("[data-role-badge]")["data-role-badge"],
            entry.at_css("[data-history-actor]").text, entry.at_css("time")["datetime"],
            entry.css("[data-history-detail]:not([data-history-detail='memo'])").map(&:text) ]
        end
      end

      sign_in platform_admin
      get admin_group_path(group)
      admin_page = Nokogiri::HTML(response.body)
      admin_history = admin_page.at_css("#group_operation_history")
      admin_entries = admin_history.css("[data-history-entry]")
      expect(admin_entries.map { |entry| entry["data-history-kind"] }).to eq(
        entries.map { |entry| entry["data-history-kind"] }
      )
      expect(history_signatures.call(admin_entries)).to eq(history_signatures.call(entries))
      expect(admin_history.text).to include("ADMIN_ONLY_SUSPEND_NOTE", "ADMIN_ONLY_RESTORE_NOTE")
      expect(admin_page.at_css(%(a[href="#{new_group_closure_path(group)}"]))).to be_nil
      expect(admin_page.at_css(%(a[href="#{new_group_reactivation_request_path(group)}"]))).to be_nil
    end

    it "rolls back a close when lifecycle event creation fails" do
      sign_in user
      allow(GroupLifecycleEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupLifecycleEvent.new))
      event_count = GroupLifecycleEvent.count
      post group_closures_path(group), params: {
        group: { closure_reason: "Close atomically" }
      }
      expect(response).to have_http_status(:unprocessable_content)
      expect(group.reload).to be_active
      expect(group.closed_at).to be_nil
      expect(group.closure_reason).to be_nil
      expect(GroupLifecycleEvent.count).to eq(event_count)
    end

    it "rolls back a reactivation request when lifecycle event creation fails" do
      group.update!(lifecycle_status: :inactive, closure_reason: "Completed", closed_at: Time.current)
      sign_in user
      allow(GroupLifecycleEvent).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(GroupLifecycleEvent.new))
      event_count = GroupLifecycleEvent.count

      post group_reactivation_requests_path(group)

      expect(response).to have_http_status(:unprocessable_content)
      expect(group.reload).to be_inactive
      expect(GroupLifecycleEvent.count).to eq(event_count)
    end
  end

  describe "group admin transfer" do
    let(:group) { Group.create!(lifecycle_status: :active, group_admin: user, name: "Admin transfer", group_type: :public_group) }
    let(:new_admin) { User.create!(name: "New admin", email: "request-new-admin@example.com", password: "password123!", password_confirmation: "password123!") }

    it "transfers to an active member and lets the former admin leave normally" do
      new_admin_membership = group.group_memberships.create!(user: new_admin, status: :active)
      former_admin_membership = group.group_memberships.find_by!(user: user)
      jjaek = user.jjaeks.create!(group: group, content: "Existing content")
      sign_in user

      get group_members_path(group)
      members_page = Nokogiri::HTML(response.body)
      admin_row = members_page.at_css("#group_membership_#{former_admin_membership.id}")
      expect(admin_row.text).to include(user.name, "동아리 관리자")
      expect(admin_row.at_css("a[href='#{new_group_admin_transfer_request_path(group)}']")).to be_nil
      expect(members_page.at_css(%(form[action="#{group_admin_transfer_requests_path(group)}"]))).to be_nil

      get edit_group_path(group)
      settings = Nokogiri::HTML(response.body)
      operations = settings.css("#group_operation_history, #group-admin-transfer-settings, #group-close-settings")
      expect(operations.map { |section| section["id"] }).to eq(%w[group_operation_history group-admin-transfer-settings group-close-settings])
      transfer_link = settings.at_css(%(#group-admin-transfer-settings a[href="#{new_group_admin_transfer_request_path(group)}"]))
      expect(transfer_link["class"].split).to include("ui-button-danger")
      expect(transfer_link["data-confirm-navigation-message-value"]).to eq(I18n.t("groups.internal_admin_transfer.confirm_start"))
      expect(settings.at_css("#group-information-settings")).to be_present
      expect(settings.at_css("#group-branding-settings")).to be_present
      expect(response.body).not_to include(new_admin.name)

      get new_group_admin_transfer_request_path(group)
      transfer_page = Nokogiri::HTML(response.body)
      expect(response).to have_http_status(:ok)
      expect(transfer_page.at_css(%(a[data-back-link][href="#{edit_group_path(group)}"]))).to be_present
      transfer_context = transfer_page.at_css("[data-group-action-context]")
      expect(transfer_context.text).to include(group.name, "동아리 관리자", user.name)
      expect(transfer_context.at_css(%(img[alt="#{user.name}"]))).to be_present
      expect(transfer_context.at_css("[data-group-type='public_group']")).to be_present
      expect(transfer_context.at_css("[data-field='current-status']").text.strip).to eq(I18n.t("groups.current_statuses.active"))
      expect(transfer_page.at_css("input[name='new_admin_id']")).to be_nil
      candidate_row = transfer_page.at_css("[data-admin-transfer-candidate]")
      confirm_path = confirm_group_admin_transfer_requests_path(group, target_id: new_admin.id)
      expect(candidate_row.at_css(%(a[href="#{confirm_path}"]))).to be_present
      expect(candidate_row.at_css(%(img[alt="#{new_admin.name}"]))).to be_present
      expect(candidate_row.text).to include(new_admin.name)
      expect(response.body).not_to include(new_admin.email)
      expect(candidate_row.at_css("[data-membership-role='member']").text.strip).to eq("회원")
      expect(candidate_row.at_css("[data-membership-status='active']").text.strip).to eq("참여 중")

      get confirm_path
      expect(response).to have_http_status(:ok)
      form = Nokogiri::HTML(response.body).at_css(%(form[action="#{group_admin_transfer_requests_path(group)}"]))
      expect(form["data-turbo-confirm"]).to be_present
      fields = %w[target_id expected_admin_id expected_admin_transfer_version].to_h do |field|
        [ field, form.at_css(%(input[name="#{field}"]))["value"] ]
      end
      expect(fields).to eq("target_id" => new_admin.id.to_s, "expected_admin_id" => user.id.to_s,
        "expected_admin_transfer_version" => group.admin_transfer_version.to_s)

      post group_admin_transfer_requests_path(group), params: fields
      expect(response).to redirect_to(edit_group_path(group))
      expect(group.reload.group_admin).to eq(user)
      transfer = group.admin_transfer_requests.pending.sole

      sign_in new_admin
      patch accept_group_admin_transfer_request_path(transfer)
      expect(response).to redirect_to(group_path(group))
      expect(group.reload.group_admin).to eq(new_admin)
      expect(former_admin_membership.reload).to be_active
      expect(new_admin_membership.reload).to be_active

      expect do
        patch accept_group_admin_transfer_request_path(transfer)
      end.not_to change(GroupMembershipEvent, :count)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.processed"))

      expect(group.group_membership_events.where(admin_transfer_request_id: transfer.id).pluck(:event_type))
        .to contain_exactly("admin_role_revoked", "admin_role_granted")

      sign_in user
      get edit_group_path(group)
      expect(response).to redirect_to(root_path)

      sign_in new_admin
      get edit_group_path(group)
      expect(response).to have_http_status(:ok)

      sign_in user
      expect {
        delete group_group_membership_path(group, former_admin_membership)
      }.to change(GroupMembership, :count).by(-1)
      expect(group.reload.group_admin).to eq(new_admin)
      expect(new_admin_membership.reload).to be_active
      expect(group.jjaeks).to contain_exactly(jjaek)
      expect(jjaek.reload.user).to eq(user)
    end

    it "lets a global admin transfer a private inactive group through general scope" do
      global_admin = User.create!(name: "Global admin", email: "request-transfer-global-admin@example.com", password: "password123!", global_admin: true)
      group.update!(group_type: :private_group)
      group.group_memberships.create!(user: new_admin, status: :active)
      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      sign_in global_admin

      get new_group_admin_transfer_path(group)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(group.name, new_admin.name)

      post group_admin_transfers_path(group), params: { new_admin_id: new_admin.id }

      expect(response).to redirect_to(admin_group_path(group))
      expect(group.reload.group_admin).to eq(new_admin)
    end

    it "keeps the selected candidate when transfer validation fails" do
      other_candidate = User.create!(name: "Other candidate", email: "request-other-admin@example.com", password: "password123!")
      group.group_memberships.create!(user: new_admin, status: :active)
      group.group_memberships.create!(user: other_candidate, status: :active)
      sign_in User.create!(name: "Global admin", email: "request-transfer-retry-admin@example.com", password: "password123!", global_admin: true)
      allow_any_instance_of(Group).to receive(:transfer_admin_to!).and_raise(ActiveRecord::RecordInvalid.new(group))

      post group_admin_transfers_path(group), params: { new_admin_id: other_candidate.id }

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      selected_candidate = page.at_css(%(input[name="new_admin_id"][value="#{other_candidate.id}"][checked]))
      expect(selected_candidate).to be_present
      expect(selected_candidate.ancestors("label").first.at_css(%(img[alt="#{other_candidate.name}"]))).to be_present
    end

    it "blocks non-admin, non-active targets, and pending groups" do
      active_member = new_admin
      group.group_memberships.create!(user: active_member, status: :active)
      outsider = User.create!(name: "Outsider", email: "request-outsider-admin@example.com", password: "password123!", password_confirmation: "password123!")

      sign_in active_member
      get new_group_admin_transfer_request_path(group)
      expect(response).to redirect_to(groups_path)
      post group_admin_transfer_requests_path(group), params: { target_id: active_member.id, expected_admin_id: user.id,
        expected_admin_transfer_version: group.admin_transfer_version }
      expect(response).to redirect_to(groups_path)
      expect(group.reload.group_admin).to eq(user)

      sign_in user
      post group_admin_transfer_requests_path(group), params: { target_id: outsider.id, expected_admin_id: user.id,
        expected_admin_transfer_version: group.admin_transfer_version }
      expect(response).to redirect_to(new_group_admin_transfer_request_path(group))
      expect(flash[:alert]).to eq(I18n.t("groups.internal_admin_transfer.target_unavailable"))
      expect(group.reload.group_admin).to eq(user)
      expect(group.admin_transfer_requests).to be_empty

      pending_group = Group.create!(group_admin: user, name: "Pending transfer", group_type: :public_group, application_purpose: "Pending")
      pending_group.group_memberships.create!(user: active_member, status: :active)
      get edit_group_path(pending_group)
      expect(response.body).not_to include("관리자 권한 이전")
      get new_group_admin_transfer_request_path(pending_group)
      expect(response).to redirect_to(groups_path)
      post group_admin_transfer_requests_path(pending_group), params: { target_id: active_member.id, expected_admin_id: user.id,
        expected_admin_transfer_version: pending_group.admin_transfer_version }
      expect(response).to redirect_to(groups_path)
      expect(pending_group.reload.group_admin).to eq(user)
      expect(pending_group.admin_transfer_requests).to be_empty
    end
  end
end
