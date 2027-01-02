require "rails_helper"

RSpec.describe "Concurrent internal group admin transfer" do
  include PostgresLockHelpers

  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(6) }
  let!(:owner) { create_user("Owner") }
  let!(:target) { create_user("Target") }
  let!(:group) { Group.create!(name: "Concurrent group transfer", group_admin: owner, lifecycle_status: :active) }
  let!(:membership) { group.group_memberships.create!(user: target, status: :active) }
  let!(:request) do
    Groups::RequestAdminTransfer.new(group, actor: owner, target:, expected_admin_id: owner.id,
      expected_admin_transfer_version: group.admin_transfer_version).call!
  end

  after do
    Array(@threads).each do |thread|
      thread.kill if thread.alive?
      thread.join
    rescue StandardError
      # Thread#value reports the worker error in the example.
    end
    ModerationAction.where(target: membership, actor: owner).delete_all
    group.destroy!
    target.destroy!
    owner.destroy!
    @platform_admin&.update_column(:global_admin, false)
    @platform_admin&.destroy!
    @replacement&.destroy!
  end

  it "serializes acceptance and cancellation and refuses the cancellation after acceptance commits" do
    stale_result = race(
      first: -> { accept_request },
      second: -> { GroupAdminTransferRequest.find(request.id).cancel!(by: User.find(owner.id)) }
    )

    expect(stale_result).to be_a(GroupAdminTransferRequest::StaleAction)
    expect(group.reload).to have_attributes(group_admin: target, admin_transfer_version: 1)
    expect(request.reload).to be_accepted
    expect(request.events.pluck(:event_type)).to contain_exactly("requested", "accepted")
    expect(transfer_notifications.pluck(:action, :recipient_id)).to contain_exactly(
      [ "group_admin_transfer_requested", target.id ],
      [ "group_admin_transfer_completed", owner.id ]
    )
  end

  it "refuses acceptance when membership activity suspension commits first" do
    stale_result = race(
      first: -> do
        GroupMemberships::SuspendActivity.new(GroupMembership.find(membership.id),
          actor: User.find(owner.id), public_reason: "Review").call!
      end,
      second: -> { accept_request }
    )

    expect(stale_result).to be_a(GroupAdminTransferRequest::StaleAction)
    expect(group.reload.group_admin).to eq(owner)
    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "target_activity_suspended")
    expect(request.events.pluck(:event_type)).to contain_exactly("requested", "automatically_cancelled")
    expect(transfer_notifications.pluck(:action, :recipient_id)).to contain_exactly(
      [ "group_admin_transfer_requested", target.id ],
      [ "group_admin_transfer_auto_cancelled", target.id ]
    )
  end

  it "cancels the pending request when a platform transfer commits first and keeps its legacy notifications" do
    @platform_admin = create_user("Platform admin", global_admin: true)
    @replacement = create_user("Replacement")
    group.group_memberships.create!(user: @replacement, status: :active)

    stale_result = race(
      first: -> do
        Group.find(group.id).transfer_admin_to!(User.find(@replacement.id), by: User.find(@platform_admin.id))
      end,
      second: -> { accept_request }
    )

    expect(stale_result).to be_a(GroupAdminTransferRequest::StaleAction)
    expect(group.reload).to have_attributes(group_admin: @replacement, admin_transfer_version: 1)
    expect(request.reload).to have_attributes(status: "cancelled", cancellation_reason: "admin_changed")
    expect(request.events.automatically_cancelled.sole).to have_attributes(actor: @platform_admin, authority: "platform")
    expect(group.group_membership_events.where(admin_transfer_request: request)).to be_empty
    expect(transfer_notifications.pluck(:action, :recipient_id)).to contain_exactly(
      [ "group_admin_transfer_requested", target.id ],
      [ "group_admin_transfer_auto_cancelled", owner.id ],
      [ "group_admin_transfer_auto_cancelled", target.id ]
    )
    expect(Notification.where(actor: @platform_admin).pluck(:action, :recipient_id)).to contain_exactly(
      [ "group_admin_role_revoked", owner.id ],
      [ "group_admin_role_granted", @replacement.id ]
    )
  end

  def transfer_notifications
    Notification.where(notifiable_type: "GroupAdminTransferEvent", notifiable_id: request.events.select(:id))
  end

  def create_user(name, **attributes)
    User.create!(name:, email: "group-transfer-race-#{name.parameterize}-#{suffix}@example.com", password: "password123!", **attributes)
  end

  def accept_request
    Group.find(group.id).accept_admin_transfer!(GroupAdminTransferRequest.find(request.id), by: User.find(target.id))
  end

  def race(first:, second:)
    first_ready = Queue.new
    finish_first = Queue.new
    first_thread = start_worker do
      Group.transaction do
        first.call
        first_ready << backend_pid
        finish_first.pop
      end
    end
    blocker = Timeout.timeout(15) { first_ready.pop }

    second_ready = Queue.new
    second_thread = start_worker do
      second_ready << backend_pid
      second.call
    rescue GroupAdminTransferRequest::StaleAction => error
      error
    end
    wait_for_blocked_connection(waiter: Timeout.timeout(15) { second_ready.pop }, blocker:)

    finish_first << true
    Timeout.timeout(15) do
      first_thread.value
      second_thread.value
    end
  ensure
    finish_first << true
  end

  def start_worker(&work)
    thread = Thread.new { User.connection_pool.with_connection { work.call } }
    (@threads ||= []) << thread
    thread
  end

  def backend_pid
    User.connection_pool.with_connection { |connection| connection.select_value("SELECT pg_backend_pid()") }
  end
end
