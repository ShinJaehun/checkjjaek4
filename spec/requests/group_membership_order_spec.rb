require "rails_helper"

RSpec.describe "Personal group membership order", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "order-reader@example.com", password: "password123!") }
  let!(:owner) { User.create!(name: "Owner", email: "order-owner@example.com", password: "password123!") }
  let!(:memberships) do
    3.times.map do |index|
      group = Group.create!(group_admin: owner, name: "Club #{index}", lifecycle_status: :active,
                            group_type: :private_group, created_at: Time.zone.parse("2026-10-20 12:00:00") + index.days)
      group.group_memberships.create!(user:, status: :active)
    end
  end

  def index_group_paths
    Nokogiri::HTML(response.body).css("[data-group-grid] article h3 a").map { |link| link["href"] }
  end

  def modal_field(name)
    Nokogiri::HTML(response.body).at_css("input[name='#{name}']")["value"]
  end

  def modal_membership_ids
    JSON.parse(modal_field("draft")).fetch("membership_ids")
  end

  def open_management
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
  end

  def save_draft(ids, excluded_group_ids: nil, version: nil, headers: {})
    unless version
      open_management
      version = modal_field("version")
      excluded_group_ids ||= JSON.parse(modal_field("draft")).fetch("excluded_group_ids")
    end

    patch groups_membership_order_path, headers:, params: {
      version:, draft: { membership_ids: ids, excluded_group_ids: excluded_group_ids || [] }.to_json
    }
  end

  it "requires sign in for both loading the dialog and saving" do
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    expect(response).to redirect_to(new_user_session_path)
    patch groups_membership_order_path, params: { draft: { membership_ids: memberships.map(&:id), excluded_group_ids: [] }.to_json }
    expect(response).to redirect_to(new_user_session_path)
    expect(memberships.map { |membership| membership.reload.position }).to eq([ nil, nil, nil ])
  end

  it "shows the initial order and loads the complete order into the dialog without changing positions" do
    sign_in user
    get groups_path
    expect(index_group_paths).to eq(memberships.reverse.map { |membership| group_path(membership.group) })
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("button[aria-controls='group-membership-order-dialog']").text.strip).to eq(I18n.t("groups.membership_order.title"))
    expect(page.at_css("#group-membership-order-dialog h2").text).to eq(I18n.t("groups.membership_order.title"))
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }

    expect(response).to have_http_status(:ok)
    expect(modal_membership_ids).to eq(memberships.reverse.map(&:id))
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("form[action='#{groups_membership_order_path}']")).to be_present
    expect(page.at_css("turbo-frame#group-membership-order-frame")).to be_present
    expect(page.at_css("button[type='submit'][disabled]")).to be_present
    expect(page.css("[data-group-membership-sort-handle]")).to be_empty
    expect(page.css("button[data-membership-order-direction='up']").size).to eq(3)
    expect(page.css("button[data-membership-order-direction='down']").size).to eq(3)
    expect(memberships.map { |membership| membership.reload.position }).to eq([ nil, nil, nil ])
  end

  %i[html turbo_stream].each do |format|
    it "saves the full #{format} form and preserves its order after refreshing" do
      sign_in user
      ordered = [ memberships.second, memberships.last, memberships.first ]
      ids = ordered.map(&:id)
      paths = ordered.map { |membership| group_path(membership.group) }
      headers = format == :turbo_stream ? { "Accept" => "text/vnd.turbo-stream.html" } : {}

      save_draft(ids, headers:)

      if format == :turbo_stream
        expect(response).to have_http_status(:ok)
        streams = Nokogiri::HTML(response.body)
        expect(index_group_paths).to eq(paths)
        expect(streams.at_css("turbo-stream[target='group-membership-order-content'] [data-result='saved']")).to be_present
        expect(streams.at_css("turbo-stream[target='flash-messages']").text).to include(I18n.t("groups.membership_order.saved"))
      else
        expect(response).to redirect_to(groups_path)
        expect(response).to have_http_status(:see_other)
        expect(flash[:notice]).to eq(I18n.t("groups.membership_order.saved"))
      end
      2.times do
        get groups_path
        expect(index_group_paths).to eq(paths)
      end
      get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
      expect(modal_membership_ids).to eq(ids)
      expect(owner.group_memberships.pluck(:position)).to all(be_nil)
    end
  end

  it "keeps each user's chosen order independent" do
    sign_in user
    save_draft(memberships.map(&:id))
    sign_in owner
    owned = owner.group_memberships.order(:id).to_a
    owner_ids = [ owned.second.id, owned.first.id, owned.last.id ]
    save_draft(owner_ids)
    expect(response).to redirect_to(groups_path)
    get groups_path
    expect(index_group_paths).to eq([ owned.second, owned.first, owned.last ].map { |membership| group_path(membership.group) })
    sign_in user
    get groups_path
    expect(index_group_paths).to eq(memberships.map { |membership| group_path(membership.group) })
  end

  it "appends a new join and moves a left group behind current memberships" do
    sign_in user
    first, leaving, hidden = memberships
    hidden.update!(moderation_status: :activity_suspended)
    save_draft([ hidden.id, first.id, leaving.id ], excluded_group_ids: [ hidden.group_id ])
    expect(response).to redirect_to(groups_path)
    joining = Group.create!(group_admin: owner, name: "New public club", lifecycle_status: :active, created_at: 1.year.ago)
    post group_group_memberships_path(joining)
    expect(response).to redirect_to(group_path(joining))
    joined_membership = joining.group_memberships.find_by!(user:)
    expect(joined_membership.position).to be_nil
    get groups_path
    expect(index_group_paths).to eq([ group_path(first.group), group_path(leaving.group), group_path(joining) ])

    delete group_group_membership_path(leaving.group, leaving)

    expect(response).to redirect_to(groups_path)
    get groups_path
    expect(index_group_paths).to eq([ group_path(first.group), group_path(joining), group_path(leaving.group_id) ])
    open_management
    expect(modal_membership_ids).to eq([ hidden.id, first.id, joined_membership.id ])
  end

  it "keeps multiple excluded memberships in their slots through a reorder and eligibility recovery" do
    first, second, third = memberships
    fourth, fifth = %w[Fourth Fifth].map do |name|
      club = Group.create!(group_admin: owner, name:, lifecycle_status: :active)
      club.group_memberships.create!(user:, status: :active)
    end
    original_order = [ first, second, third, fourth, fifth ]
    original_order.each_with_index { |membership, index| membership.update!(position: (index + 1) * 2) }
    GroupMemberships::SuspendActivity.new(second, actor: owner, public_reason: "other").call!
    fourth.group.update!(operation_suspended_at: Time.current)
    sign_in user

    save_draft(original_order.map(&:id), excluded_group_ids: [ second.group_id, fourth.group_id ])
    expect(response).to redirect_to(groups_path)
    ordered_ids = [ fifth.id, second.id, third.id, fourth.id, first.id ]
    save_draft(ordered_ids)

    expect(response).to redirect_to(groups_path)
    expect(user.group_memberships.order(:position).pluck(:id, :position)).to eq(ordered_ids.zip(1..5))
    expect(user.group_list_hidings.pluck(:group_id)).to contain_exactly(second.group_id, fourth.group_id)
    open_management
    expect(modal_membership_ids).to eq(ordered_ids)
    get groups_path
    expect(index_group_paths).to eq([ fifth, third, first ].map { |membership| group_path(membership.group) })

    GroupMemberships::RestoreActivity.new(second, expected_action_id: second.current_activity_suspension_action&.id, actor: owner, public_reason: "Restored").call!
    get groups_path
    expect(index_group_paths).to eq([ fifth, second, third, first ].map { |membership| group_path(membership.group) })
    expect(user.group_list_hidings.pluck(:group_id)).to eq([ fourth.group_id ])

    fourth.group.update!(operation_suspended_at: nil)
    get groups_path
    expect(index_group_paths).to eq([ fifth, second, third, fourth, first ].map { |membership| group_path(membership.group) })
    expect(user.group_list_hidings).to be_empty
    expect(user.group_memberships.order(:position).pluck(:id, :position)).to eq(ordered_ids.zip(1..5))
  end

  it "uses the saved order across three-card desktop pages while editing all clubs in one dialog" do
    4.times do |index|
      group = Group.create!(group_admin: owner, name: "Extra #{index}", lifecycle_status: :active)
      memberships << group.group_memberships.create!(user:, status: :active)
    end
    activity = owner.jjaeks.create!(group: memberships.first.group, content: "Existing recent group activity")
    sign_in user
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    expect(modal_membership_ids).to contain_exactly(*memberships.map(&:id))
    expect(Nokogiri::HTML(response.body).at_css("[data-controller='group-carousel']")).to be_nil
    ordered = memberships.rotate(2)
    save_draft(ordered.map(&:id))
    get groups_path

    page = Nokogiri::HTML(response.body)
    cards = page.css("[data-group-carousel-target='card']")
    expect(cards.each_slice(3).map(&:size)).to eq([ 3, 3, 1 ])
    expect(cards.reject { |card| card.key?("hidden") }.size).to eq(3)
    expect(page.at_css("[data-group-carousel-target='position']").text.strip).to eq("1 / 3")
    expect(index_group_paths).to eq(ordered.map { |membership| group_path(membership.group) })
    expect(response.body).to include(activity.content)
  end

  %i[duplicate missing foreign pending invited ended malformed absent].each do |invalid_order|
    it "rejects #{invalid_order} IDs without changing any positions" do
      ids = memberships.map(&:id)
      case invalid_order
      when :duplicate
        ids[1] = ids.first
      when :missing
        ids.pop
      when :foreign
        ids[1] = memberships.second.group.group_memberships.find_by!(user: owner).id
      when :pending, :invited, :ended
        if invalid_order == :ended
          club = Group.create!(group_admin: owner, name: "Excluded", application_purpose: "Read")
          excluded = club.group_memberships.create!(user:, status: :active)
          club.update!(lifecycle_status: :rejected)
        else
          club = Group.create!(group_admin: owner, name: "Excluded", lifecycle_status: :active)
          excluded = club.group_memberships.create!(user:, status: invalid_order)
        end
        ids << excluded.id
      when :malformed
        ids[1] = "#{ids[1]}garbage"
      when :absent
        ids = nil
      end
      positions = GroupMembership.order(:id).pluck(:id, :position)
      sign_in user

      save_draft(ids)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("groups.membership_order.failed"))
      expect(GroupMembership.order(:id).pluck(:id, :position)).to eq(positions)
    end
  end

  %i[join leave removed].each do |change|
    it "refuses a stale editing list after a concurrent #{change}" do
      sign_in user
      open_management
      version = modal_field("version")
      submitted_ids = modal_membership_ids
      if change == :join
        club = Group.create!(group_admin: owner, name: "Joined while editing", lifecycle_status: :active)
        post group_group_memberships_path(club)
      elsif change == :leave
        delete group_group_membership_path(memberships.last.group, memberships.last)
      else
        sign_in owner
        delete remove_group_group_membership_path(memberships.last.group, memberships.last)
        sign_in user
      end
      positions = user.group_memberships.order(:id).pluck(:id, :position)

      save_draft(submitted_ids, version:)

      expect(response).to have_http_status(:unprocessable_content)
      expect(user.group_memberships.order(:id).pluck(:id, :position)).to eq(positions)
    end
  end

  it "refuses a stale draft after another save reorders the same membership IDs" do
    sign_in user
    open_management
    stale_version = modal_field("version")
    save_draft(memberships.map(&:id))
    expect(response).to redirect_to(groups_path)

    save_draft(memberships.reverse.map(&:id), version: stale_version)
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.group_memberships.order(:position).ids).to eq(memberships.map(&:id))
  end

  it "rolls back new exclusions, restored exclusions, and positions if a position write fails" do
    sign_in user
    to_hide, first_visible, to_restore = memberships
    [ to_hide, to_restore ].each { |membership| membership.update!(moderation_status: :activity_suspended) }
    user.group_list_hidings.create!(group: to_restore.group)
    allow_any_instance_of(GroupMembership).to receive(:update!).and_call_original
    allow_any_instance_of(GroupMembership).to receive(:update!).with(position: 2) do
      expect(user.group_list_hidings.pluck(:group_id)).to eq([ to_hide.group_id ])
      expect(first_visible.reload.position).to eq(1)
      raise ActiveRecord::RecordInvalid.new(to_restore)
    end

    save_draft([ first_visible.id, to_restore.id, to_hide.id ], excluded_group_ids: [ to_hide.group_id ])

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("groups.membership_order.failed"))
    expect(user.group_list_hidings.pluck(:group_id)).to eq([ to_restore.group_id ])
    expect(user.group_memberships.pluck(:position)).to all(be_nil)
  end

  it "rolls back a batch if a membership's status changes during the save" do
    sign_in user
    to_hide, first_visible, last_visible = memberships
    to_hide.update!(moderation_status: :activity_suspended)
    allow(GroupMembership).to receive(:reorder_for!).and_wrap_original do |original, **arguments|
      original.call(**arguments)
      last_visible.update!(moderation_status: :activity_suspended)
    end

    save_draft([ first_visible.id, last_visible.id, to_hide.id ], excluded_group_ids: [ to_hide.group_id ])

    expect(response).to have_http_status(:unprocessable_content)
    expect(user.group_list_hidings).to be_empty
    expect(user.group_memberships.pluck(:position)).to all(be_nil)
    expect(last_visible.reload).not_to be_activity_suspended
  end

  it "retains MembershipScope and the existing private, pending, and inactive access boundaries" do
    pending = Group.create!(group_admin: user, name: "My opening", application_purpose: "Read together")
    inactive = memberships.first.group
    inactive.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
    memberships.second.update!(moderation_status: :activity_suspended)
    inactive.update!(operation_suspended_at: Time.current)
    inaccessible = Group.create!(group_admin: owner, name: "Not a member", group_type: :private_group, lifecycle_status: :active)
    ended = Group.create!(group_admin: user, name: "Cancelled opening", application_purpose: "Read")
    ended.update!(lifecycle_status: :cancelled)
    sign_in user
    expected_ids = memberships.map(&:id) + [ pending.group_memberships.find_by!(user:).id ]

    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    expect(modal_membership_ids).to contain_exactly(*expected_ids)
    expect(response.body).not_to include(inaccessible.name, ended.name)
    save_draft(expected_ids)
    expect(response).to redirect_to(groups_path)
    get group_path(inaccessible)
    expect(response).to redirect_to(groups_path)
    get edit_group_path(inactive)
    expect(response).to redirect_to(root_path)
    get group_path(pending)
    expect(response).to have_http_status(:ok)
    expect(GroupPolicy.new(user, inactive).read_jjaeks?).to be(true)
    expect(GroupPolicy.new(user, inactive).create_jjaek?).to be(false)
  end
end
