class ApplicationController < ActionController::Base
  include Pundit::Authorization

  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :reject_suspended_session!
  before_action :authenticate_user!, unless: :devise_controller?
  before_action :configure_permitted_parameters, if: :devise_controller?

  rescue_from Pundit::NotAuthorizedError, with: :user_not_authorized
  rescue_from FeedPage::InvalidCursor, with: -> { head :bad_request }

  protected

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up, keys: [ :name, :handle, :terms_accepted ])
  end

  def after_sign_in_path_for(resource)
    resource.is_a?(User) && resource.global_admin? ? admin_root_path : root_path
  end

  def after_sign_out_path_for(_resource_or_scope)
    new_user_session_path
  end

  private

  def with_active_user_lock
    # Serialize with account withdrawal while allowing unrelated FK key-share locks.
    current_user.with_lock("FOR NO KEY UPDATE") do
      raise Pundit::NotAuthorizedError unless current_user.active_account? && !current_user.suspended?

      yield
    end
  end

  def with_relationship_user_locks(target)
    User.with_relationship_locks(current_user, target) do
      pundit_reset!
      raise Pundit::NotAuthorizedError unless current_user.active_account? && !current_user.suspended?

      yield
    end
  end

  def feed_page_request?
    request.get? && request.format.turbo_stream? &&
      request.headers["X-Feed-Pagination"] == "true" && params[:cursor].present?
  end

  def prepare_feed_response_format
    return unless request.format.turbo_stream?
    return if feed_page_request?

    # Turbo can retain its stream Accept header while following a form redirect.
    request.format = :html
    self.formats = [ :html ]
  end

  def render_feed_page(context:, next_url:)
    render "feeds/page", locals: { page: @feed_page, context:, next_url:, profile_user: @user, book: @book }
  end

  def authentication_rate_limit_exceeded
    self.resource = resource_class.new
    request.env["devise.allow_params_authentication"] = false
    flash.now[:alert] = authentication_rate_limit_message
    render :new, formats: :html, status: :too_many_requests
  end

  def authentication_rate_limit_message
    t("auth.alerts.rate_limited")
  end

  def render_content_rate_limit_flash(message)
    flash.now[:alert] = message
    render turbo_stream: turbo_stream.update("flash-messages", partial: "shared/flash"), status: :too_many_requests
  end

  def reject_suspended_session!
    return unless current_user&.suspended?

    reason = current_user.current_suspension_action&.public_reason
    reason = User.suspension_reason_label(reason) if reason.present?
    message = reason.present? ? t("auth.alerts.suspended", reason:) : t("auth.alerts.suspended_fallback")
    sign_out current_user
    redirect_to new_user_session_path, alert: message, status: :see_other
  end

  def prepare_jjaek_feed_cards_for(jjaeks)
    prepare_jjaek_card_summaries_for(jjaeks)
    prepare_current_reading_states_for(jjaeks)
    prepare_visible_requote_counts_for(jjaeks)
  end

  def prepare_current_reading_states_for(jjaeks)
    records = Array(jjaeks).reject(&:deleted?)
    ActiveRecord::Associations::Preloader.new(records:, associations: :attached_books).call
    records = records.select { |jjaek| jjaek.single_attached_book.present? }
    @current_reading_states ||= {}
    return if records.empty?

    entries = policy_scope(BookshelfEntry, policy_scope_class: BookshelfEntryPolicy::ReadingStateScope)
      .where(user_id: records.map(&:user_id), book_id: records.map { |jjaek| jjaek.single_attached_book.id })
      .includes(user_book: :sticker_definitions)
    entries.each do |entry|
      @current_reading_states[[ entry.user_id, entry.book_id ]] = entry.user_book
    end
  end

  def prepare_jjaek_card_summaries_for(jjaeks)
    prepare_attached_books_for(jjaeks)
    prepare_jjaek_comment_counts_for(jjaeks)
    prepare_jjaek_like_summaries_for(jjaeks)
    prepare_personal_requote_statuses_for(jjaeks)
  end

  def prepare_attached_books_for(jjaeks)
    ActiveRecord::Associations::Preloader.new(
      records: Array(jjaeks), associations: [ :attached_books, :jjaek_book_attachments,
        { photos_attachments: :blob }, { quoted_jjaek: [ :attached_books, { photos_attachments: :blob } ] } ]
    ).call
  end

  def prepare_jjaek_comment_counts_for(jjaeks)
    ids = Array(jjaeks).filter_map(&:id).uniq
    @jjaek_comment_counts = ids.to_h { |id| [ id, 0 ] }
    return if ids.empty?

    @jjaek_comment_counts.merge!(Comment.where(jjaek_id: ids).group(:jjaek_id).count)
  end

  def prepare_jjaek_like_summaries_for(jjaeks)
    records_by_id = Array(jjaeks).select(&:persisted?).index_by(&:id)
    ids = records_by_id.keys
    @jjaek_like_counts = ids.to_h { |id| [ id, 0 ] }
    @current_user_likes_by_jjaek_id = ids.to_h { |id| [ id, nil ] }
    return if ids.empty?

    @jjaek_like_counts.merge!(Like.where(jjaek_id: ids).group(:jjaek_id).count)
    return unless current_user

    Like.where(jjaek_id: ids, user_id: current_user.id).each do |like|
      like.jjaek = records_by_id.fetch(like.jjaek_id)
      @current_user_likes_by_jjaek_id[like.jjaek_id] = like
    end
  end

  def prepare_personal_requote_statuses_for(jjaeks)
    source_ids = Array(jjaeks).reject(&:requote?).filter_map(&:id).uniq
    @personal_requote_status_by_source_id = source_ids.index_with(false)
    return if source_ids.empty? || !current_user

    Jjaek.where(user_id: current_user.id, group_id: nil, quoted_jjaek_id: source_ids)
      .pluck(:quoted_jjaek_id).each { |id| @personal_requote_status_by_source_id[id] = true }
  end

  def prepare_group_share_destinations_for(jjaeks)
    @group_share_destinations_by_jjaek_id = JjaekPolicy.group_share_destinations_for(current_user, Array(jjaeks))
  end

  def prepare_visible_requote_counts_for(jjaeks)
    records = Array(jjaeks)
    original_ids = records.reject(&:requote?).filter_map(&:id).uniq

    @visible_requote_counts_by_jjaek_id = {}
    return if original_ids.empty?

    readable_requotes = policy_scope(Jjaek)
      .where(quoted_jjaek_id: original_ids)
    @visible_requote_counts_by_jjaek_id = readable_requotes.group(:quoted_jjaek_id).count
    return unless current_user

    own_original_ids = records.filter_map do |jjaek|
      jjaek.id if jjaek.user_id == current_user.id && policy(jjaek).view_requotes?
    end
    return if own_original_ids.empty?

    restricted_counts = JjaekPolicy::RestrictedRequoteScope
      .new(current_user, Jjaek.where(quoted_jjaek_id: own_original_ids))
      .resolve.group(:quoted_jjaek_id).count
    restricted_counts.each do |original_id, count|
      @visible_requote_counts_by_jjaek_id[original_id] = @visible_requote_counts_by_jjaek_id.fetch(original_id, 0) + count
    end
  end

  def user_not_authorized
    redirect_back fallback_location: root_path, alert: t("auth.alerts.not_authorized")
  end
end
