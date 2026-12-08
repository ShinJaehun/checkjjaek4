require "rails_helper"
require "timeout"

RSpec.describe "Concurrent bookshelf deletion and book placement", type: :request do
  self.use_transactional_tests = false

  let(:password) { "password123!" }
  let!(:user) { User.create!(name: "Reader", email: "shelf-deletion-#{SecureRandom.hex(6)}@example.com", password:) }
  let!(:bookshelf) { user.bookshelves.create!(name: "Deletion target") }
  let!(:book) { Book.create!(title: "Book to place") }

  after do
    Array(@requests).each do |thread|
      thread.kill if thread.alive?
      thread.join
    rescue StandardError
      # Thread#value reports request errors in the example.
    end
    user.reload.destroy!
    book.destroy!
  end

  it "keeps the shelf when a book placement commits before the waiting deletion" do
    placement_session = signed_in_session
    deletion_session = signed_in_session
    placement, blocker, commit = hold_before_commit(BookshelfEntriesController, placement_session, &method(:place_book))
    deletion = start_waiting_request(BookshelvesController, deletion_session, blocker, &method(:delete_bookshelf))

    commit << true
    placed, deleted = Timeout.timeout(15) { [ placement.value, deletion.value ] }

    expect(placed.response).to have_http_status(:found)
    expect(deleted.response).to have_http_status(:see_other)
    expect(URI.parse(deleted.response.location).request_uri).to eq(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(deleted.request.flash[:alert]).to eq(I18n.t("bookshelves.alerts.not_empty"))
    expect(Bookshelf.exists?(bookshelf.id)).to be(true)
    expect(user.bookshelf_entries.find_by!(book:).bookshelf_id).to eq(bookshelf.id)
  end

  it "rejects placement into a shelf that is removed before the waiting request acquires the lock" do
    deletion_session = signed_in_session
    placement_session = signed_in_session
    deletion, blocker, commit = hold_before_commit(BookshelvesController, deletion_session, &method(:delete_bookshelf))
    placement = start_waiting_request(BookshelfEntriesController, placement_session, blocker, &method(:place_book))

    commit << true
    deleted, placed = Timeout.timeout(15) { [ deletion.value, placement.value ] }

    expect(deleted.response).to have_http_status(:see_other)
    expect(deleted.request.flash[:notice]).to eq(I18n.t("bookshelves.notices.destroyed", bookshelf_name: bookshelf.name))
    expect(placed.response).to have_http_status(:not_found)
    expect(Bookshelf.exists?(bookshelf.id)).to be(false)
    expect(user.user_books).to be_empty
    expect(user.bookshelf_entries).to be_empty
    expect(user.book_activities).to be_empty
  end

  it "reports a failed deletion when a placement outside the user lock wins the foreign key race" do
    deleting_row = Queue.new
    resume_delete = Queue.new
    test_thread = Thread.current
    allow_any_instance_of(Bookshelf).to receive(:destroy_row).and_wrap_original do |original|
      unless Thread.current == test_thread
        deleting_row << true
        resume_delete.pop
      end
      original.call
    end

    deletion = start_request(signed_in_session, &method(:delete_bookshelf))
    Timeout.timeout(15) { deleting_row.pop }
    # This write uses the test thread's connection and bypasses the controller lock.
    entry = Timeout.timeout(15) { user.bookshelf_entries.create!(book:, bookshelf:) }
    resume_delete << true
    deleted = Timeout.timeout(15) { deletion.value }

    expect(deleted.response).to have_http_status(:see_other)
    expect(URI.parse(deleted.response.location).request_uri).to eq(user_library_path(user, bookshelf_id: bookshelf.id))
    expect(deleted.request.flash[:alert]).to eq(I18n.t("bookshelves.alerts.destroy_failed"))
    expect(deleted.request.flash[:notice]).not_to eq(I18n.t("bookshelves.notices.destroyed", bookshelf_name: bookshelf.name))
    expect(Bookshelf.exists?(bookshelf.id)).to be(true)
    expect(entry.reload.bookshelf_id).to eq(bookshelf.id)
  end

  def place_book(session)
    session.post(bookshelf_entries_path, params: { book_id: book.id, bookshelf_entry: { bookshelf_id: bookshelf.id } })
  end

  def delete_bookshelf(session)
    session.delete(bookshelf_path(bookshelf))
  end

  def signed_in_session
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post(user_session_path, params: { user: { email: user.email, password: } })
    expect(session.response).to have_http_status(:found)
    session
  end

  def start_request(session)
    thread = Thread.new do
      User.connection_pool.with_connection do
        yield session
        session
      end
    end
    (@requests ||= []) << thread
    thread
  end

  def hold_before_commit(controller, session, &request)
    ready_to_commit = Queue.new
    commit = Queue.new
    allow_any_instance_of(controller).to receive(:with_active_user_lock).and_wrap_original do |original, &action|
      original.call do
        result = action.call
        ready_to_commit << backend_pid
        commit.pop
        result
      end
    end

    thread = start_request(session, &request)
    [ thread, Timeout.timeout(15) { ready_to_commit.pop }, commit ]
  end

  def start_waiting_request(controller, session, blocker, &request)
    waiting = Queue.new
    allow_any_instance_of(controller).to receive(:with_active_user_lock).and_wrap_original do |original, &action|
      waiting << backend_pid
      original.call(&action)
    end

    thread = start_request(session, &request)
    waiter = Timeout.timeout(15) { waiting.pop }
    wait_for_blocked_connection(waiter:, blocker:)
    thread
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
