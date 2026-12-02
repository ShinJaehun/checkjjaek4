class UserAvatarsController < ApplicationController
  include AuthenticatedImageDelivery

  def show
    user = User.find_by_public_param!(params[:user_id])
    size = params.fetch(:size, "128")
    attachment = user.avatar_attachment
    raise ActiveRecord::RecordNotFound unless %w[128 512].include?(size) && !user.withdrawn? && attachment
    original = attachment.blob
    if original.metadata["jjaek_photo"] || original.metadata["group_image"] || original.attachments.where(record_type: "ActiveStorage::VariantRecord").exists?
      raise ActiveRecord::RecordNotFound
    end

    blob = ImageProcessingLock.synchronize do
      attachment.variant(resize_to_fill: [ size.to_i, size.to_i ]).processed.image.blob
    end

    current_user.reload
    user.reload
    current_attachment = user.avatar_attachment
    unless current_user.active_account? && !current_user.suspended? && !user.withdrawn? &&
        current_attachment == attachment && current_attachment.blob_id == original.id
      return head :not_found
    end

    send_image_blob(blob)
  rescue ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError
    head :not_found
  end
end
