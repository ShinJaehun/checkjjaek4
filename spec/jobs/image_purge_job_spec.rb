require "rails_helper"
require "timeout"

RSpec.describe ImagePurgeJob, type: :job do
  self.use_transactional_tests = false
  include ActiveSupport::Testing::TimeHelpers

  before(:context) do
    raise "Use the Rails test database for queue specs" unless Rails.env.test?

    @queue_schema = "image_purge_queue_#{SecureRandom.hex(6)}"
    primary = ActiveRecord::Base.connection_pool
    primary.with_connection do |connection|
      original_path = connection.schema_search_path
      connection.create_schema(@queue_schema)
      begin
        connection.schema_search_path = @queue_schema
        ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
      ensure
        connection.schema_search_path = original_path
        connection.schema_cache.clear!
      end
    end
    SolidQueue::Record.establish_connection(primary.db_config.configuration_hash.merge(schema_search_path: @queue_schema))
  end

  after(:context) do
    if @queue_schema
      SolidQueue::Record.remove_connection
      ActiveRecord::Base.connection_pool.with_connection { |connection| connection.drop_schema(@queue_schema, if_exists: true) }
    end
  end

  before do
    SolidQueue::Job.delete_all
    adapter = ActiveJob::QueueAdapters::SolidQueueAdapter.new
    [ PurgeJjaekPhotoJob, PurgeGroupImageJob, PurgeBookNoteImageJob ].each do |job_class|
      allow(job_class).to receive(:queue_adapter).and_return(adapter)
    end
  end

  def claim(queue = "default")
    process = SolidQueue::Process.register(kind: "Worker", name: SecureRandom.hex(6), pid: Process.pid)
    SolidQueue::ReadyExecution.claim([ queue ], 1, process.id).sole
  end

  def queued_for(job_class, target_id)
    SolidQueue::Job.where(class_name: job_class.name).select { |job| job.arguments.fetch("arguments") == [ target_id ] }
  end

  it "suppresses duplicate ready jobs and distinguishes serialized targets and classes" do
    allow(Rails.logger).to receive(:error).and_call_original
    expect(PurgeJjaekPhotoJob.perform_later(12)).to be_truthy
    expect(PurgeJjaekPhotoJob.perform_later(12)).to be(false)
    expect(PurgeJjaekPhotoJob.enqueue_cleanup(12)).to be(false)
    expect(Rails.logger).not_to have_received(:error).with(/Image purge enqueue failed/)
    expect(PurgeJjaekPhotoJob.perform_later(123)).to be_truthy
    expect(PurgeJjaekPhotoJob.perform_later("12")).to be_truthy
    expect(PurgeGroupImageJob.perform_later(12)).to be_truthy
    expect(SolidQueue::ReadyExecution.count).to eq(4)
  end

  it "logs a Queue DB connection failure during the duplicate check" do
    allow(SolidQueue::Job).to receive(:connection_pool).and_raise(ActiveRecord::ConnectionNotEstablished, "Queue unavailable")
    allow(Rails.logger).to receive(:error).and_call_original

    expect(PurgeGroupImageJob.enqueue_cleanup(42)).to be(false)
    expect(Rails.logger).to have_received(:error).with(
      "Image purge enqueue failed job=PurgeGroupImageJob blob_id=42 error=ActiveRecord::ConnectionNotEstablished"
    )
  end

  it "suppresses a claimed job and permits a new enqueue after completion or terminal failure" do
    PurgeJjaekPhotoJob.perform_later(0)
    execution = claim

    expect(PurgeJjaekPhotoJob.perform_later(0)).to be(false)
    execution.perform
    expect(execution.job.reload).to be_finished

    PurgeJjaekPhotoJob.perform_later(0)
    failed = claim
    failed.failed_with(IOError.new("Worker interrupted"))
    expect(failed.job.reload).to be_failed
    expect(PurgeJjaekPhotoJob.perform_later(0)).to be_truthy
    expect(SolidQueue::ReadyExecution.count).to eq(1)
  end

  it "serializes concurrent enqueue attempts until the first Queue DB transaction commits" do
    backend_pids = Queue.new
    concurrent_enqueue = nil
    SolidQueue::Job.transaction do
      PurgeGroupImageJob.perform_later(42)
      concurrent_enqueue = Thread.new do
        SolidQueue::Job.connection_pool.with_connection do |connection|
          backend_pids << connection.raw_connection.backend_pid
          PurgeGroupImageJob.perform_later(42)
        end
      end

      Timeout.timeout(5) do
        pid = Integer(backend_pids.pop)
        ActiveRecord::Base.connection_pool.with_connection do |connection|
          sql = "SELECT EXISTS (SELECT 1 FROM pg_locks WHERE pid = #{pid} AND locktype = 'advisory' AND NOT granted)"
          ActiveRecord::Base.uncached do
            until connection.select_value(sql)
              raise "Concurrent enqueue did not wait for the advisory lock" unless concurrent_enqueue.alive?

              sleep 0.01
            end
          end
        end
      end
    end

    Timeout.timeout(5) { expect(concurrent_enqueue.value).to be(false) }
    expect(SolidQueue::ReadyExecution.count).to eq(1)
  ensure
    concurrent_enqueue&.kill
    concurrent_enqueue&.join
  end

  it "deduplicates delayed jobs at registration after commit and skips registration after rollback" do
    allow(PurgeBookNoteImageJob).to receive(:enqueue_after_transaction_commit).and_return(true)

    ActiveRecord::Base.transaction do
      PurgeBookNoteImageJob.set(wait: 1.hour).perform_later(12)
      PurgeBookNoteImageJob.perform_later(12)
      expect(SolidQueue::Job.count).to eq(0)
    end
    ActiveRecord::Base.transaction do
      PurgeBookNoteImageJob.perform_later(13)
      raise ActiveRecord::Rollback
    end

    expect(SolidQueue::ScheduledExecution.sole.job.arguments.fetch("arguments")).to eq([ 12 ])
    expect(SolidQueue::Job.count).to eq(1)
  end

  [
    [ PurgeJjaekPhotoJob, CleanupJjaekPhotosJob, "jjaek_photo" ],
    [ PurgeGroupImageJob, CleanupGroupImagesJob, "group_image" ],
    [ PurgeBookNoteImageJob, CleanupBookNoteImagesJob, nil ]
  ].each do |purge_job, cleanup_job, metadata_key|
    it "keeps a single retry for #{purge_job.name} through a storage outage and cleans up after recovery" do
      ActiveRecord::Base.transaction do
        blob = ActiveStorage::Blob.create_and_upload!(
          io: StringIO.new("image data"), filename: "image.webp", content_type: "image/webp",
          metadata: metadata_key ? { metadata_key => true } : {}
        )
        blob.update!(created_at: 25.hours.ago)
        target = blob
        unless metadata_key
          owner = User.create!(name: "Reader", email: "purge-queue-reader@example.com", password: "password123!")
          user_book = owner.bookshelf_entries.create!(book: Book.create!(title: "Cleanup")).user_book
          target = user_book.book_note_images.create!(user: owner, blob:, state: :temporary, expires_at: 1.minute.ago)
        end
        queue = "purge_test"
        first_job = purge_job.set(queue:).perform_later(target.id)
        2.times { cleanup_job.perform_now }
        expect(queued_for(purge_job, target.id).map(&:active_job_id)).to eq([ first_job.job_id ])

        allow(blob.service).to receive(:delete).with(blob.key) do
          expect(purge_job.perform_later(target.id)).to be(false)
          raise IOError, "Storage unavailable"
        end
        execution = claim(queue)
        allow(execution.job).to receive(:finished!).and_wrap_original do |finish|
          expect(SolidQueue::ClaimedExecution.exists?(execution.id)).to be(true)
          expect(SolidQueue::ScheduledExecution.sole.job.active_job_id).to eq(first_job.job_id)
          finish.call
        end
        execution.perform

        expect(target.reload).to be_persisted
        expect(blob.reload.byte_size).to be_positive
        expect(blob.service.exist?(blob.key)).to be(true)
        retry_job = SolidQueue::ScheduledExecution.sole.job
        expect(retry_job.active_job_id).to eq(first_job.job_id)
        2.times { cleanup_job.perform_now }
        expect(queued_for(purge_job, target.id).reject(&:finished?)).to eq([ retry_job ])

        allow(blob.service).to receive(:delete).with(blob.key).and_call_original
        travel_to(retry_job.scheduled_at + 1.second) do
          SolidQueue::ScheduledExecution.dispatch_next_batch(10)
          claim(queue).perform
        end
        expect(target.class.exists?(target.id)).to be(false)
        expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
        expect(blob.service.exist?(blob.key)).to be(false)

        purge_job.set(queue:).perform_later(target.id)
        repeated = claim(queue)
        repeated.perform
        expect(repeated.job.reload).to be_finished
        expect(SolidQueue::ScheduledExecution.count).to eq(0)
        raise ActiveRecord::Rollback
      ensure
        if blob
          allow(blob.service).to receive(:delete).with(blob.key).and_call_original
          blob.service.delete(blob.key)
        end
      end
    end
  end

  { PurgeJjaekPhotoJob => "jjaek_photo", PurgeGroupImageJob => "group_image" }.each do |purge_job, metadata_key|
    it "completes #{purge_job.name} if the blob is deleted before it obtains the row lock" do
      ActiveRecord::Base.transaction do
        blob = ActiveStorage::Blob.create_before_direct_upload!(
          filename: "already-deleted.webp", byte_size: 1, checksum: "test", metadata: { metadata_key => true }
        )
        allow(ImageProcessingLock).to receive(:synchronize).and_wrap_original do |lock, &operation|
          lock.call do
            blob.destroy!
            operation.call
          end
        end

        purge_job.perform_later(blob.id)
        execution = claim
        execution.perform

        expect(execution.job.reload).to be_finished
        expect(SolidQueue::ScheduledExecution.count).to eq(0)
        raise ActiveRecord::Rollback
      end
    end
  end
end
