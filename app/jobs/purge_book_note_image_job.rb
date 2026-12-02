class PurgeBookNoteImageJob < ApplicationJob
  retry_on StandardError, wait: :polynomially_longer, attempts: :unlimited

  def perform(image_id)
    BookNoteImage.transaction do
      image = BookNoteImage.purgeable.lock.find_by(id: image_id)
      next unless image

      blob = image.blob
      if blob.attachments.exists?
        raise ActiveRecord::RecordNotDestroyed, "Book note image blob has an unexpected attachment"
      end

      # Purgeable images fail access checks. Wait for any transform already in flight before collecting its keys.
      variant_blobs = ImageProcessingLock.synchronize do
        blob.variant_records.includes(image_attachment: :blob).filter_map { |record| record.image.blob }
      end

      # Keep the reservation and keys until every object deletion succeeds.
      variant_blobs.each { |variant_blob| variant_blob.service.delete(variant_blob.key) }
      blob.service.delete(blob.key)
      image.destroy!
      blob.destroy!
    end
  end
end
