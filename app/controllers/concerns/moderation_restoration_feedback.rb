module ModerationRestorationFeedback
  private

  def restoration_error_message(error, fallback:, form_available:)
    if form_available && error.is_a?(ActiveRecord::RecordInvalid) && error.record.is_a?(ModerationAction)
      errors = error.record.errors
      reason_errors = errors.where(:public_reason)
      reason_errors.each { |reason_error| @moderation_action.errors.import(reason_error) }
      return if reason_errors.any? && reason_errors.size == errors.size
    end

    t(fallback)
  end
end
