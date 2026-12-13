class ImagePurgeJob < ApplicationJob
  around_enqueue :enqueue_unless_purge_pending

  def self.enqueue_cleanup(blob_id)
    perform_later(blob_id) do |job|
      # Deduplication also returns false, without an enqueue error.
      log_enqueue_failure(blob_id, job.enqueue_error) if job.enqueue_error
    end
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError,
         ActiveRecord::ConnectionNotEstablished, ActiveRecord::StatementInvalid => error
    log_enqueue_failure(blob_id, error)
    false
  end

  def self.log_enqueue_failure(blob_id, error)
    Rails.logger.error("Image purge enqueue failed job=#{name} blob_id=#{blob_id} error=#{error.class}")
  end
  private_class_method :log_enqueue_failure

  private

  def enqueue_unless_purge_pending
    return yield unless queue_adapter.is_a?(ActiveJob::QueueAdapters::SolidQueueAdapter)

    target = serialize.fetch("arguments").to_json
    lock_key = "image-purge:#{self.class.name}:#{target}"

    # Active Job runs enqueue callbacks when it calls the adapter, including after commit.
    SolidQueue::Job.connection_pool.with_connection do |connection|
      connection.transaction do
        connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(#{connection.quote(lock_key)}, 0))")
        SolidQueue::Job.uncached do
          pending = SolidQueue::Job.where(class_name: self.class.name, finished_at: nil)
            .where.missing(:failed_execution)
            .where("(solid_queue_jobs.arguments::jsonb -> 'arguments') = ?::jsonb", target)

          yield if retrying_claimed_purge?(pending) || !pending.exists?
        end
      end
    end
  end

  def retrying_claimed_purge?(pending)
    # Solid Queue records the scheduled retry before it finishes this claim.
    # Allow that handoff even if older duplicate jobs already exist.
    executions.to_i.positive? && provider_job_id &&
      pending.joins(:claimed_execution).exists?(id: provider_job_id, active_job_id: job_id)
  end
end
