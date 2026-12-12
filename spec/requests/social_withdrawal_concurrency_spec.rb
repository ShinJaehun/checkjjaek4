require "rails_helper"
require "timeout"

RSpec.describe "Concurrent social creation and account withdrawal", type: :request do
  self.use_transactional_tests = false

  let(:password) { "password123!" }
  let(:suffix) { SecureRandom.hex(6) }
  let!(:reader) { User.create!(name: "Reader", email: "social-withdrawal-reader-#{suffix}@example.com", password:) }
  let!(:owner) { User.create!(name: "Owner", email: "social-withdrawal-owner-#{suffix}@example.com", password:) }
  let(:actor) { reader }
  let(:withdrawing_user) { reader }
  let(:create_action) { :create }
  let(:create_params) { {} }
  let(:expected_membership_events) { [] }
  let(:notification_request) do
    path = create_path
    params = create_params
    ->(session) { session.post(path, params:) }
  end

  after do
    Array(@requests).each do |thread|
      thread.kill if thread.alive?
      thread.join
    rescue StandardError
      # The request error is reported by Thread#value in the example.
    end
    @group&.destroy!
    reader.reload.destroy!
    owner.reload.destroy!
  end

  shared_examples "creation serialized with withdrawal" do
    it "does not save an already authenticated request after withdrawal commits" do
      write_session = signed_in_session(actor)
      withdrawal_session = signed_in_session(withdrawing_user)
      path = create_path
      params = create_params
      before_create = Queue.new
      resume_create = Queue.new
      allow_any_instance_of(controller_class).to receive(create_action).and_wrap_original do |action|
        before_create << true
        resume_create.pop
        action.call
      end

      creation = start_request(write_session) { |session| session.post(path, params:) }
      Timeout.timeout(15) { before_create.pop }
      expect(Timeout.timeout(15) { withdraw(withdrawal_session).status }).to eq(303)
      expect(withdrawing_user.reload).to be_withdrawn

      resume_create << true
      response = Timeout.timeout(15) { creation.value }
      expect(URI.parse(response.location).path).to eq(root_path)
      expect(write_session.request.flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      expect(records).to be_empty
      expect(GroupMembershipEvent.where(user: reader)).to be_empty
      expect(withdrawn_user_notifications).to be_empty
    end

    it "makes withdrawal wait for a starting creation and then removes its record" do
      write_session = signed_in_session(actor)
      withdrawal_session = signed_in_session(withdrawing_user)
      path = create_path
      params = create_params
      write_pid = Queue.new
      resume_save = Queue.new
      save_result = Queue.new
      allow_any_instance_of(records.klass).to receive(:save).and_wrap_original do |original|
        write_pid << backend_pid
        resume_save.pop
        original.call.tap { |saved| save_result << saved }
      end
      withdrawal_pid = Queue.new
      allow_any_instance_of(Users::WithdrawAccount).to receive(:call!).and_wrap_original do |original|
        withdrawal_pid << backend_pid
        original.call
      end

      creation = start_request(write_session) { |session| session.post(path, params:) }
      blocker = Timeout.timeout(15) { write_pid.pop }
      withdrawal = start_request(withdrawal_session) { |session| withdraw(session) }
      waiter = Timeout.timeout(15) { withdrawal_pid.pop }
      wait_for_blocked_connection(waiter:, blocker:)

      resume_save << true
      created, withdrawn = Timeout.timeout(15) { [ creation.value, withdrawal.value ] }
      expect(save_result.pop(true)).to be(true)
      expect(created.status).to eq(302)
      expect(URI.parse(created.location).path).to eq(success_path)
      expect(withdrawn.status).to eq(303)
      expect(withdrawing_user.reload).to be_withdrawn
      expect(records).to be_empty
      expect(GroupMembershipEvent.where(user: reader, actor:).pluck(:event_type)).to eq(expected_membership_events)
    end
  end

  shared_examples "notification delivery serialized with withdrawal" do
    it "skips the notification when withdrawal commits after the write and before delivery" do
      write_session = signed_in_session(actor)
      withdrawal_session = signed_in_session(withdrawing_user)
      send_request = notification_request
      before_delivery = Queue.new
      resume_delivery = Queue.new
      allow(notification_dispatcher).to receive(notification_method).and_wrap_original do |original, *args, **kwargs|
        before_delivery << true
        resume_delivery.pop
        original.call(*args, **kwargs)
      end

      write = start_request(write_session, &send_request)
      Timeout.timeout(15) { before_delivery.pop }
      expect(records.count).to eq(1)
      expect(Timeout.timeout(15) { withdraw(withdrawal_session).status }).to eq(303)
      expect(withdrawing_user.reload).to be_withdrawn
      expect(withdrawn_user_notifications).to be_empty

      resume_delivery << true
      expect(Timeout.timeout(15) { write.value.status }).to eq(302)
      expect(records).to be_empty
      expect(withdrawn_user_notifications).to be_empty
      expect(GroupMembershipEvent.where(user: reader, actor:).pluck(:event_type)).to eq(expected_membership_events)
    end

    it "makes withdrawal wait for notification storage and then removes the notification" do
      write_session = signed_in_session(actor)
      withdrawal_session = signed_in_session(withdrawing_user)
      send_request = notification_request
      delivery_pid = Queue.new
      resume_delivery = Queue.new
      delivered_id = Queue.new
      allow(Notification).to receive(:notify_once).and_wrap_original do |original, **kwargs|
        delivery_pid << backend_pid
        resume_delivery.pop
        original.call(**kwargs).tap { |notification| delivered_id << notification.id }
      end
      withdrawal_pid = Queue.new
      allow_any_instance_of(Users::WithdrawAccount).to receive(:call!).and_wrap_original do |original|
        withdrawal_pid << backend_pid
        original.call
      end

      write = start_request(write_session, &send_request)
      blocker = Timeout.timeout(15) { delivery_pid.pop }
      expect(records.count).to eq(1)
      withdrawal = start_request(withdrawal_session) { |session| withdraw(session) }
      waiter = Timeout.timeout(15) { withdrawal_pid.pop }
      wait_for_blocked_connection(waiter:, blocker:)

      resume_delivery << true
      written, withdrawn = Timeout.timeout(15) { [ write.value, withdrawal.value ] }
      expect(written.status).to eq(302)
      expect(withdrawn.status).to eq(303)
      expect(withdrawing_user.reload).to be_withdrawn
      expect(Notification.exists?(delivered_id.pop(true))).to be(false)
      expect(records).to be_empty
      expect(withdrawn_user_notifications).to be_empty
      expect(GroupMembershipEvent.where(user: reader, actor:).pluck(:event_type)).to eq(expected_membership_events)
    end
  end

  shared_examples "reciprocal creation without deadlock" do
    it "serializes both directions on the lower User ID" do
      first_session = signed_in_session(reader)
      second_session = signed_in_session(owner)
      first_path = create_path
      second_path = reverse_path
      request_pid = Queue.new

      first, second = User.transaction do
        blocker = backend_pid
        User.lock("FOR NO KEY UPDATE").find(reader.id)
        first = start_request(first_session) do |session|
          request_pid << backend_pid
          session.post(first_path)
        end
        wait_for_blocked_connection(waiter: Timeout.timeout(15) { request_pid.pop }, blocker:)
        second = start_request(second_session) do |session|
          request_pid << backend_pid
          session.post(second_path)
        end
        wait_for_blocked_connection(waiter: Timeout.timeout(15) { request_pid.pop })
        [ first, second ]
      end

      responses = Timeout.timeout(15) { [ first.value, second.value ] }
      expect(responses.map(&:status)).to eq([ 302, 302 ])
      expect(first_session.request.flash[:notice]).to eq(I18n.t(create_notice))
      expect(second_session.request.flash[:alert]).to eq(reverse_alert)
      expect(pair_records.count).to eq(pair_count)
    end
  end

  context "with a like" do
    let(:controller_class) { LikesController }
    let(:jjaek) { owner.jjaeks.create!(content: "Public post") }
    let(:create_path) { jjaek_like_path(jjaek) }
    let(:success_path) { root_path }
    let(:records) { jjaek.likes.where(user: reader) }

    include_examples "creation serialized with withdrawal"
  end

  context "with a request to join an approval group" do
    let(:controller_class) { GroupMembershipsController }
    let(:group) { @group = Group.create!(group_admin: owner, name: "Readers", lifecycle_status: :active, group_type: :approval_group) }
    let(:create_path) { group_group_memberships_path(group) }
    let(:success_path) { group_path(group) }
    let(:records) { group.group_memberships.where(user: reader) }
    let(:expected_membership_events) { %w[requested_to_join] }

    include_examples "creation serialized with withdrawal"
  end

  context "with a follow" do
    let(:controller_class) { FollowsController }
    let(:create_path) { user_follow_path(owner) }
    let(:success_path) { user_path(owner) }
    let(:records) { Follow.where(follower: reader, followee: owner) }

    include_examples "creation serialized with withdrawal"

    context "when the followee withdraws" do
      let(:withdrawing_user) { owner }

      include_examples "creation serialized with withdrawal"
    end

    let(:reverse_path) { user_follow_path(reader) }
    let(:create_notice) { "follows.notices.created" }
    let(:reverse_alert) { nil }
    let(:pair_records) { records.or(Follow.where(follower: owner, followee: reader)) }
    let(:pair_count) { 2 }

    include_examples "reciprocal creation without deadlock"
  end

  context "with a book friendship request" do
    let(:controller_class) { BookFriendshipsController }
    let(:create_path) { user_book_friendship_path(owner) }
    let(:success_path) { user_path(owner) }
    let(:records) { BookFriendship.where(requester: reader, addressee: owner) }
    let(:notification_dispatcher) { Notification }
    let(:notification_method) { :notify_book_friendship_requested }

    include_examples "creation serialized with withdrawal"
    include_examples "notification delivery serialized with withdrawal"

    context "when the addressee withdraws" do
      let(:withdrawing_user) { owner }

      include_examples "creation serialized with withdrawal"
      include_examples "notification delivery serialized with withdrawal"
    end

    let(:reverse_path) { user_book_friendship_path(reader) }
    let(:create_notice) { "book_friendships.notices.created" }
    let(:reverse_alert) { I18n.t("book_friendships.alerts.already_exists") }
    let(:pair_records) { records.or(BookFriendship.where(requester: owner, addressee: reader)) }
    let(:pair_count) { 1 }

    include_examples "reciprocal creation without deadlock"
  end

  context "with a book friendship acceptance" do
    let(:actor) { owner }
    let(:friendship) { BookFriendship.create!(requester: reader, addressee: owner) }
    let(:records) { BookFriendship.accepted_only.where(id: friendship.id) }
    let(:notification_dispatcher) { Notification }
    let(:notification_method) { :notify_book_friendship_accepted }
    let(:notification_request) do
      path = user_book_friendship_path(reader)
      params = { friendship_id: friendship.id, friendship_status: "pending" }
      ->(session) { session.patch(path, params:) }
    end

    context "when the requester withdraws" do
      include_examples "notification delivery serialized with withdrawal"
    end

    context "when the addressee withdraws" do
      let(:withdrawing_user) { owner }

      include_examples "notification delivery serialized with withdrawal"
    end
  end

  context "with a private group invitation" do
    let(:actor) { owner }
    let(:controller_class) { GroupMembershipsController }
    let(:group) { @group = Group.create!(group_admin: owner, name: "Readers", lifecycle_status: :active, group_type: :private_group) }
    let(:create_action) { :invite }
    let(:create_path) { invite_group_group_memberships_path(group) }
    let(:create_params) { { user_id: reader.id } }
    let(:success_path) { group_members_path(group) }
    let(:records) { group.group_memberships.where(user: reader) }
    let(:expected_membership_events) { %w[invited] }
    let(:notification_dispatcher) { Notifications::GroupMembershipNotifier }
    let(:notification_method) { :deliver_to }

    include_examples "creation serialized with withdrawal"
    include_examples "notification delivery serialized with withdrawal"
  end

  def signed_in_session(user)
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post user_session_path, params: { user: { email: user.email, password: } }
    expect(session.response).to have_http_status(:found)
    session
  end

  def start_request(session)
    thread = Thread.new do
      User.connection_pool.with_connection do
        yield session
        session.response
      end
    end
    (@requests ||= []) << thread
    thread
  end

  def withdraw(session)
    session.delete account_withdrawal_path, params: { account_withdrawal: { current_password: password } }
    session.response
  end

  def backend_pid
    User.connection_pool.with_connection { |connection| connection.select_value("SELECT pg_backend_pid()") }
  end

  def withdrawn_user_notifications
    Notification.where(actor: withdrawing_user).or(Notification.where(recipient: withdrawing_user))
  end

  def wait_for_blocked_connection(waiter:, blocker: nil)
    blockers = "pg_blocking_pids(#{Integer(waiter)})"
    waiting = blocker ? "SELECT #{Integer(blocker)} = ANY(#{blockers})" : "SELECT cardinality(#{blockers}) > 0"
    User.uncached do
      User.connection_pool.with_connection do |connection|
        Timeout.timeout(15) do
          until connection.select_value(waiting)
            Thread.pass
          end
        end
      end
    end
  end
end
