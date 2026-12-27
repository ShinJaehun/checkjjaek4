require "rails_helper"
require "timeout"

RSpec.describe "Concurrent content creation and account or friendship changes", type: :request do
  include PostgresLockHelpers

  self.use_transactional_tests = false

  let(:password) { "password123!" }
  let(:suffix) { SecureRandom.hex(6) }
  let(:owner) { @owner = create_user("Owner") }
  let(:writer) { create_user("Writer") }
  let(:content) { "Concurrent content" }
  let(:create_path) { jjaeks_path }
  let(:create_params) { { jjaek: { content: } } }
  let(:create_headers) { {} }
  let(:records) { writer.jjaeks }

  after do
    Array(@threads).each do |thread|
      thread.kill if thread.alive?
      thread.join
    rescue StandardError
      # Thread#value reports request errors in the example.
    end
    @group&.jjaeks&.destroy_all
    @group&.destroy!
    ModerationAction.where(actor: @moderator).delete_all if @moderator
    @moderator&.update_column(:global_admin, false)
    writer.reload.destroy!
    @owner&.reload&.destroy!
    @moderator&.destroy!
    @book&.destroy!
    new_photo_blobs.find_each { |blob| PurgeJjaekPhotoJob.perform_now(blob.id) } if @existing_photo_blob_ids
  end

  context "with a personal Jjaek" do
    it "rejects creation when the writer withdraws first" do
      expect_denied_creation_after { withdraw(writer) }
      expect(writer.reload).to be_withdrawn
    end

    it "rejects creation when the writer is suspended first" do
      expect_denied_creation_after { suspend_writer }
      expect(writer.reload).to be_suspended
    end

    it "makes withdrawal wait for the save and preserves the anonymized writer's post" do
      created, = create_before_change { withdraw(User.find(writer.id)) }

      expect(created).to have_http_status(:see_other)
      expect(records.sole).to have_attributes(content:, user_id: writer.id)
      expect(writer.reload).to have_attributes(name: User::WITHDRAWN_NAME, withdrawn_at: be_present)
    end
  end

  context "with a Group" do
    let(:group) do
      @group = Group.create!(group_admin: owner, name: "Concurrent readers", lifecycle_status: :active)
      @group.group_memberships.create!(user: writer, status: :active)
      @group
    end
    let(:create_path) { group_jjaeks_path(group) }

    it "rejects a Group Jjaek after account suspension even with an active membership" do
      expect_denied_creation_after { suspend_writer }

      expect(group.active_member?(writer)).to be(true)
    end

    context "with a comment" do
      let(:parent) { owner.jjaeks.create!(group:, content: "Existing Group Jjaek") }
      let(:create_path) { jjaek_comments_path(parent) }
      let(:create_params) { { comment: { content: } } }
      let(:records) { parent.comments.where(user: writer) }

      it "rejects an in-flight comment after the writer withdraws" do
        expect_denied_creation_after { withdraw(writer) }

        expect(parent.reload).to be_persisted
      end
    end
  end

  context "with a profile Jjaek" do
    let!(:friendship) { BookFriendship.create!(addressee: owner, requester: writer, status: :accepted) }
    let(:create_params) { { jjaek: { content:, target_user_id: owner.id } } }

    it "rejects creation when the profile owner withdraws first" do
      expect_denied_creation_after { withdraw(owner) }
      expect(owner.reload).to be_withdrawn
    end

    context "with a book and a photo" do
      let(:book) { @book = Book.create!(title: "Concurrent attachment") }
      let(:photo) do
        Rack::Test::UploadedFile.new(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png"), "image/png")
      end
      let(:create_params) { { selected_books: [ book.id ], jjaek: super().fetch(:jjaek).merge(photo_files: [ photo ]) } }
      let(:create_headers) { { "X-Jjaek-Composer" => "true", "Accept" => "text/vnd.turbo-stream.html, text/html" } }

      it "rejects creation after friendship removal and leaves the staged photo for the existing purge" do
        @existing_photo_blob_ids = JjaekPhotoUpload.original_blobs.ids
        allow(JjaekPhotoUpload).to receive(:enabled?).and_return(true)
        allow(PurgeJjaekPhotoJob).to receive(:perform_later)

        response = expect_denied_creation_after { friendship.with_lock { friendship.destroy! } }

        expect(response.headers["X-Jjaek-Saved-Location"]).to be_nil
        blob = new_photo_blobs.sole
        expect(blob.attachments).to be_empty
        expect(blob.service.exist?(blob.key)).to be(false)
        expect(JjaekPhotoUpload.where(user: writer)).to be_empty
        expect(JjaekBookAttachment.where(book:)).to be_empty
        expect(PurgeJjaekPhotoJob).to have_received(:perform_later).with(blob.id).once
      end
    end

    it "makes friendship removal wait for the save and preserves the conversation" do
      removal_session = signed_in_session(owner)
      path = user_book_friendship_path(writer)
      params = { friendship_id: friendship.id, friendship_status: friendship.status }

      created, removed = create_before_change do
        removal_session.delete(path, params:)
        removal_session.response
      end

      expect(created).to have_http_status(:see_other)
      expect(removed).to have_http_status(:found)
      expect(BookFriendship.exists?(friendship.id)).to be(false)
      expect(records.sole).to have_attributes(content:, target_user_id: owner.id, visibility: "book_friends")
    end
  end

  def expect_denied_creation_after
    session = signed_in_session(writer)
    path = create_path
    params = create_params
    headers = create_headers
    request_pid = Queue.new

    creation = User.transaction do
      yield
      blocker = backend_pid
      request = start_thread do
        request_pid << backend_pid
        session.post(path, params:, headers:)
        session.response
      end
      wait_for_blocked_connection(waiter: Timeout.timeout(15) { request_pid.pop }, blocker:)
      request
    end

    response = Timeout.timeout(15) { creation.value }
    expect(response).to have_http_status(:found)
    expect(URI.parse(response.location).path).to eq(root_path)
    expect(session.request.flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(records).to be_empty
    expect(Notification.where(actor: writer, action: %i[profile_jjaek_created comment_created])).to be_empty
    response
  end

  def create_before_change(&change)
    session = signed_in_session(writer)
    path = create_path
    params = create_params
    save_pid = Queue.new
    finish_save = Queue.new
    allow_any_instance_of(Jjaek).to receive(:save).and_wrap_original do |original, *args, **kwargs|
      original.call(*args, **kwargs).tap do
        save_pid << backend_pid
        finish_save.pop
      end
    end

    creation = start_thread do
      session.post(path, params:)
      session.response
    end
    blocker = Timeout.timeout(15) { save_pid.pop }
    change_pid = Queue.new
    state_change = start_thread do
      change_pid << backend_pid
      change.call
    end
    wait_for_blocked_connection(waiter: Timeout.timeout(15) { change_pid.pop }, blocker:)

    finish_save << true
    Timeout.timeout(15) { [ creation.value, state_change.value ] }
  end

  def create_user(name, **attributes)
    User.create!(name:, email: "content-#{name.downcase}-#{suffix}@example.com", password:, **attributes)
  end

  def signed_in_session(user)
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post user_session_path, params: { user: { email: user.email, password: } }
    expect(session.response).to have_http_status(:found)
    session
  end

  def start_thread
    thread = Thread.new { User.connection_pool.with_connection { yield } }
    (@threads ||= []) << thread
    thread
  end

  def backend_pid
    User.connection_pool.with_connection { |connection| connection.select_value("SELECT pg_backend_pid()") }
  end

  def withdraw(user)
    Users::WithdrawAccount.new(user, current_password: password).call!
  end

  def suspend_writer
    @moderator = create_user("Moderator", global_admin: true)
    Users::SuspendAccount.new(writer, actor: @moderator, public_reason: "other").call!
  end

  def new_photo_blobs
    JjaekPhotoUpload.original_blobs.where.not(id: @existing_photo_blob_ids)
  end
end
