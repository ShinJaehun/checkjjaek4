require "rails_helper"
require "timeout"

RSpec.describe "Concurrent social creation and account withdrawal", type: :request do
  self.use_transactional_tests = false

  let(:password) { "password123!" }
  let(:suffix) { SecureRandom.hex(6) }
  let!(:reader) { User.create!(name: "Reader", email: "social-withdrawal-reader-#{suffix}@example.com", password:) }
  let!(:owner) { User.create!(name: "Owner", email: "social-withdrawal-owner-#{suffix}@example.com", password:) }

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
      write_session = signed_in_session
      withdrawal_session = signed_in_session
      path = create_path
      before_create = Queue.new
      resume_create = Queue.new
      allow_any_instance_of(controller_class).to receive(:create).and_wrap_original do |action|
        before_create << true
        resume_create.pop
        action.call
      end

      creation = start_request(write_session) { |session| session.post(path) }
      Timeout.timeout(15) { before_create.pop }
      expect(Timeout.timeout(15) { withdraw(withdrawal_session).status }).to eq(303)
      expect(reader.reload).to be_withdrawn

      resume_create << true
      response = Timeout.timeout(15) { creation.value }
      expect(URI.parse(response.location).path).to eq(root_path)
      expect(records).to be_empty
      expect(GroupMembershipEvent.where(user: reader)).to be_empty
      expect(Notification.where(actor: reader)).to be_empty
    end

    it "makes withdrawal wait for a starting creation and then removes its record" do
      write_session = signed_in_session
      withdrawal_session = signed_in_session
      path = create_path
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

      creation = start_request(write_session) { |session| session.post(path) }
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
      expect(reader.reload).to be_withdrawn
      expect(records).to be_empty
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

    include_examples "creation serialized with withdrawal"
  end

  def signed_in_session
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post user_session_path, params: { user: { email: reader.email, password: } }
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

  def wait_for_blocked_connection(waiter:, blocker:)
    User.uncached do
      User.connection_pool.with_connection do |connection|
        Timeout.timeout(15) do
          until connection.select_value("SELECT #{Integer(blocker)} = ANY(pg_blocking_pids(#{Integer(waiter)}))")
            Thread.pass
          end
        end
      end
    end
  end
end
