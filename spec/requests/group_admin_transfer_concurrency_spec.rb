require "rails_helper"
require "timeout"

RSpec.describe "Concurrent Group admin transfer and account withdrawal", type: :request do
  include PostgresLockHelpers

  self.use_transactional_tests = false

  let(:password) { "password123!" }
  let(:suffix) { SecureRandom.hex(6) }
  let!(:target) { User.create!(name: "Candidate", email: "transfer-target-#{suffix}@example.com", password:) }
  let!(:admin) { User.create!(name: "Group admin", email: "transfer-admin-#{suffix}@example.com", password:) }
  let!(:group) { Group.create!(group_admin: admin, name: "Concurrent transfer", lifecycle_status: :active) }
  let!(:target_membership) { group.group_memberships.create!(user: target, status: :active) }
  let(:membership_events) { group.group_membership_events.order(:id) }
  let(:transfer_notifications) do
    Notification.where(recipient: [ admin, target ], action: %i[group_admin_role_revoked group_admin_role_granted])
  end

  after do
    Array(@threads).each do |thread|
      thread.kill if thread.alive?
      thread.join
    rescue StandardError
      # Thread#value reports request errors in the example.
    end
    group.reload.destroy!
    target.reload.destroy!
    admin.reload.destroy!
    @platform_admin&.update_column(:global_admin, false)
    @platform_admin&.destroy!
  end

  it "waits on the withdrawing User before locking Group or membership and then denies transfer" do
    existing_events = membership_events.map(&:attributes)
    withdrawal_ready = Queue.new
    finish_withdrawal = Queue.new
    allow_any_instance_of(Users::WithdrawAccount).to receive(:clean_group_memberships!).and_wrap_original do |original|
      # Withdrawal holds the User lock and has yet to delete the membership.
      withdrawal_ready << backend_pid
      finish_withdrawal.pop
      original.call
    end

    transfer_session = signed_in_session(admin)
    withdrawal_session = signed_in_session(target)
    withdrawal = start_request { withdraw(withdrawal_session) }
    blocker = Timeout.timeout(15) { withdrawal_ready.pop }

    transfer_pid = Queue.new
    transfer = start_request do
      transfer_pid << backend_pid
      transfer_session.post group_admin_transfer_requests_path(group), params: {
        target_id: target.id, expected_admin_id: admin.id, expected_admin_transfer_version: group.admin_transfer_version
      }
      transfer_session.response
    end
    wait_for_blocked_connection(waiter: Timeout.timeout(15) { transfer_pid.pop }, blocker:)
    Group.transaction do
      Group.lock("FOR UPDATE NOWAIT").find(group.id)
      GroupMembership.lock("FOR UPDATE NOWAIT").find(target_membership.id)
    end

    finish_withdrawal << true
    withdrawn, denied = Timeout.timeout(15) { [ withdrawal.value, transfer.value ] }

    expect(withdrawn).to have_http_status(:see_other)
    expect(denied).to have_http_status(:see_other)
    expect(URI.parse(denied.location).path).to eq(new_group_admin_transfer_request_path(group))
    expect(group.reload.group_admin).to eq(admin)
    expect(group.admin_transfer_requests).to be_empty
    expect(target.reload).to be_withdrawn
    expect(group.active_group_memberships.pluck(:user_id)).to contain_exactly(admin.id)
    expect(GroupMembership.exists?(target_membership.id)).to be(false)
    expect(membership_events.reload.map(&:attributes)).to eq(existing_events)
    expect(transfer_notifications).to be_empty
    expect(Notification.where(recipient: [ admin, target ], notifiable_type: "GroupAdminTransferEvent")).to be_empty
  end

  it "completes a global admin's transfer first and denies the new active Group admin's withdrawal" do
    @platform_admin = User.create!(name: "Platform admin", email: "transfer-platform-#{suffix}@example.com", password:, global_admin: true)
    target_email = target.email
    bookshelf = target.default_bookshelf
    existing_events = membership_events.map(&:attributes)
    transfer_ready = Queue.new
    finish_transfer = Queue.new
    allow(Notifications::GroupLifecycleNotifier).to receive(:schedule).and_wrap_original do |original, event:, recipient_ids:|
      original.call(event:, recipient_ids:)
      if event.admin_role_granted?
        # Both history entries are written and the transfer has yet to commit.
        transfer_ready << backend_pid
        finish_transfer.pop
      end
    end

    transfer_session = signed_in_session(@platform_admin)
    withdrawal_session = signed_in_session(target)
    transfer = start_request { transfer_admin(transfer_session) }
    blocker = Timeout.timeout(15) { transfer_ready.pop }

    withdrawal_pid = Queue.new
    withdrawal = start_request do
      withdrawal_pid << backend_pid
      withdraw(withdrawal_session)
    end
    wait_for_blocked_connection(waiter: Timeout.timeout(15) { withdrawal_pid.pop }, blocker:)

    finish_transfer << true
    transferred, denied = Timeout.timeout(15) { [ transfer.value, withdrawal.value ] }

    expect(transferred).to have_http_status(:found)
    expect(URI.parse(transferred.location).path).to eq(admin_group_path(group))
    expect(denied).to have_http_status(:unprocessable_content)
    expect(denied.body).to include(I18n.t("account_withdrawals.errors.active_group_admin", groups: group.name))
    expect(group.reload.group_admin).to eq(target)
    expect(target.reload).to have_attributes(withdrawn_at: nil, email: target_email)
    expect(target.default_bookshelf).to eq(bookshelf)
    expect(group.active_group_memberships.pluck(:user_id)).to contain_exactly(admin.id, target.id)
    events_after_transfer = membership_events.reload.to_a
    expect(events_after_transfer.first(existing_events.size).map(&:attributes)).to eq(existing_events)
    expect(events_after_transfer.drop(existing_events.size)).to contain_exactly(
      have_attributes(event_type: "admin_role_revoked", user_id: admin.id, actor_id: @platform_admin.id),
      have_attributes(event_type: "admin_role_granted", user_id: target.id, actor_id: @platform_admin.id)
    )
    expect(transfer_notifications.pluck(:action, :recipient_id)).to contain_exactly(
      [ "group_admin_role_revoked", admin.id ],
      [ "group_admin_role_granted", target.id ]
    )
  end

  def signed_in_session(user)
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post user_session_path, params: { user: { email: user.email, password: } }
    expect(session.response).to have_http_status(:found)
    session
  end

  def start_request
    thread = Thread.new { User.connection_pool.with_connection { yield } }
    (@threads ||= []) << thread
    thread
  end

  def backend_pid
    User.connection_pool.with_connection { |connection| connection.select_value("SELECT pg_backend_pid()") }
  end

  def transfer_admin(session)
    session.post group_admin_transfers_path(group), params: { new_admin_id: target.id }
    session.response
  end

  def withdraw(session)
    session.delete account_withdrawal_path, params: { account_withdrawal: { current_password: password } }
    session.response
  end
end
