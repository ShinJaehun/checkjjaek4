class JjaeksController < ApplicationController
  include BookShowContext
  include GroupShowContext
  include HomeFeedContext
  include ProfileContext
  include CommentModerationHistory
  include BookSelection
  include ContentHistoryContext

  before_action :prepare_feed_response_format, only: %i[new edit show]
  before_action :no_store, only: %i[edit update]
  before_action :set_jjaek, only: :show
  before_action :set_editable_jjaek, only: %i[edit update]
  before_action :set_destroy_jjaek, only: :destroy
  before_action :build_new_jjaek, only: %i[new create]
  rate_limit to: 30, within: 5.minutes, by: -> { current_user.id },
             with: :jjaek_rate_limit_exceeded, only: :create

  def new
    if @share_to_group
      authorize @quoted_jjaek, :share_to_group?
    else
      authorize @jjaek, :create?
    end
  end

  def show
    if @profile_reaction_cleanup
      @cleanup_comments = @jjaek.comments.where(user: current_user).order(:created_at, :id)
      @cleanup_like = @jjaek.likes.find_by(user: current_user)
      return render :reaction_cleanup
    end

    @current_hide_action = @jjaek.current_hide_action if @jjaek.hidden?
    if policy(@jjaek).view_admin_inventory?
      @moderation_actions = @jjaek.moderation_actions
        .where(action_type: %i[hide restore])
        .includes(:actor)
        .order(created_at: :desc, id: :desc)
    end
    if policy(@jjaek).view_group_moderation_history?
      @group_moderation_actions = @jjaek.moderation_actions
        .where(action_type: %i[hide restore], moderation_authority: "group")
        .includes(:actor)
        .order(created_at: :desc, id: :desc)
    end
    if policy(@jjaek).view_deleted_tombstone? && !policy(@jjaek).view_admin_inventory?
      prepare_comments
      return render :hidden
    end
    if policy(@jjaek).view_hidden_placeholder?
      prepare_comments
      return render :hidden
    end
   if @jjaek.hidden? && !policy(@jjaek).view_admin_inventory?
     prepare_comments
     return render :hidden
   end

    prepare_comments
    prepare_current_reading_states_for([ @jjaek ])
    prepare_visible_requote_counts_for([ @jjaek ])
  end

  def edit
    @edit_version = @jjaek.edit_version
    prepare_attached_books
  end

  def create
    raise Pundit::NotAuthorizedError if params[:share_to_group].present? && @group.blank?
    if @group && request.path_parameters[:group_id].blank? && @quoted_jjaek.blank?
      raise Pundit::NotAuthorizedError
    end
    authorize target_user, :write_jjaek? if @group.blank? && target_user.present?
    attributes = jjaek_params.slice(:content, :visibility)
    attributes = attributes.except(:visibility) if @group.present? || @jjaek.profile_conversation?
    @jjaek.assign_attributes(attributes)
    if @group
      authorize @group, :create_jjaek?
    else
      authorize @jjaek, :create?
    end
    return render_failed_create unless prepare_photo_changes

    attempts = 0
    saved = begin
      with_create_context_lock do
        authorize @group, :create_jjaek? if @group
        if @group && @quoted_jjaek && Jjaek.exists?(user: current_user, group: @group, quoted_jjaek: @quoted_jjaek)
          @jjaek.errors.add(:quoted_jjaek_id, :taken)
          false
        else
          authorize @jjaek, :create?
          save_new_jjaek_with_photos
        end
      end
    rescue ActiveRecord::RecordNotUnique => error
      if params.key?(:selected_books) && attempts.zero? && error.message.match?(/index_books_on_(canonical_isbn|external_url)_unique/)
        attempts += 1
        build_new_jjaek
        return if performed?
        @jjaek.assign_attributes(attributes)
        retry
      end
      if @group && @quoted_jjaek
        @jjaek.errors.add(:quoted_jjaek_id, :taken)
      else
        @jjaek.errors.add(:attached_books, :invalid, message: t("book_search.errors.identity_conflict"))
      end
      false
    end

    if saved
      clear_book_selection if @selected_book_keys
      notify_jjaek_created
      respond_to_saved_jjaek(create_success_path, notice: t("jjaeks.notices.created"))
    else
      render_failed_create
    end
  ensure
    @photo_changes&.cleanup
  end

  def update
    @edit_version = params.require(:jjaek).slice(:edit_version).permit(:edit_version)[:edit_version].to_s
    photos_prepared = prepare_photo_changes
    result = if @jjaek.group
      @jjaek.group.with_lock do
        authorize @jjaek, :update?
        save_jjaek_update(photos_prepared:)
      end
    else
      save_jjaek_update(photos_prepared:)
    end

    case result
    when :conflict
      clear_book_selection if @selected_book_keys
      respond_to_jjaek_edit_conflict(jjaek_path(@jjaek, post_return_params))
    when true
      clear_book_selection if @selected_book_keys
      respond_to_saved_jjaek(jjaek_path(@jjaek, post_return_params), notice: t("jjaeks.notices.updated"))
    else
      render :edit, formats: :html, status: :unprocessable_content
    end
  ensure
    @photo_changes&.cleanup
  end

  def destroy
    group = @jjaek.group
    @jjaek.destroy_or_tombstone!
    if group.present? && policy(group).cleanup_content?
      destination = params[:return_to] == "group_restricted_content" ? group_cleanup_return_path(group) : groups_path
      redirect_to destination, notice: t("jjaeks.notices.destroyed"), status: :see_other
      return
    end
    destination = view_context.jjaek_detail_return_params(@jjaek)[:return_to]
    redirect_to destination || destroy_success_path(group), notice: t("jjaeks.notices.destroyed"), status: :see_other
  end

  private

  def respond_to_saved_jjaek(location, notice:)
    if request.headers["X-Jjaek-Composer"] == "true"
      # Fetch follows redirects and hides their headers. Acknowledge the saved
      # transaction directly, before the composer visits the return destination.
      flash[:notice] = notice
      response.set_header("X-Jjaek-Saved-Location", location)
      head :no_content
    else
      redirect_to location, notice:, status: :see_other
    end
  end

  def respond_to_jjaek_edit_conflict(location)
    message = t("content_edit.conflict")
    if request.headers["X-Jjaek-Composer"] == "true"
      flash[:alert] = message
      response.set_header("X-Jjaek-Conflict-Location", location)
      head :conflict, content_type: "text/html"
    else
      redirect_to location, alert: message, status: :see_other
    end
  end

  def prepare_photo_changes
    @photo_changes = JjaekPhotoChanges.new(
      files: params.dig(:jjaek, :photo_files) || [],
      remove_ids: params.dig(:jjaek, :remove_photo_ids) || []
    )
    @photo_changes.prepare(@jjaek)
  end

  def with_create_context_lock(&block)
    with_create_user_locks do
      if @group
        @group.with_lock { @quoted_jjaek ? @quoted_jjaek.with_lock(&block) : yield }
      elsif @quoted_jjaek
        @quoted_jjaek.with_reaction_lock(&block)
      else
        yield
      end
    end
  end

  def with_create_user_locks(&block)
    target = target_user
    return with_active_user_lock(&block) unless target

    with_relationship_user_locks(target) do
      # Acceptance and removal lock the friendship row without locking the users.
      BookFriendship.lock("FOR SHARE").between(current_user, target)
      yield
    end
  end

  def save_new_jjaek_with_photos
    @photo_changes.save(@jjaek) do |blobs|
      @jjaek.photos = blobs if blobs
      @jjaek.save
    end
  end

  def prepare_attached_books
    @selected_books = @jjaek.attached_books.to_a
    @selected_book_keys = @selected_books.map { |book| book.id.to_s }
  end

  def save_jjaek_update(photos_prepared:)
    attributes = update_jjaek_params
    books_selected = params.key?(:selected_books)
    books_valid = prepare_book_selection(flash_on_error: false) if books_selected

    result = @jjaek.with_lock do
      authorize @jjaek, :update?
      next :conflict if @edit_version != @jjaek.edit_version.to_s

      prepare_attached_books unless books_selected
      if books_selected && (!books_valid || (@jjaek.requote? && @selected_books.any?))
        @jjaek.errors.add(:attached_books, :invalid, message: t("jjaek_books.invalid_selection"))
        next false
      end
      next false unless photos_prepared

      @photo_changes.save(@jjaek) do |blobs|
        if books_selected && !@jjaek.requote?
          @jjaek.update_attached_books(books: @selected_books, attributes:, photos: blobs)
        else
          @jjaek.update_attached_books(attributes:, photos: blobs)
        end
      end
    end
    @jjaek.assign_attributes(attributes) if result == false
    result
  end

  def jjaek_rate_limit_exceeded
    message = t("jjaeks.alerts.rate_limited")
    respond_to do |format|
      format.turbo_stream { render_content_rate_limit_flash(message) }
      format.html do
        @jjaek.assign_attributes(jjaek_params)
        flash.now[:alert] = message
        render_failed_create(status: :too_many_requests)
      end
    end
  end

  def set_jjaek
    @jjaek = Jjaek.find(params[:id])

    unless policy(@jjaek).show?
      if policy(@jjaek).cleanup_profile_reactions?
        authorize @jjaek, :cleanup_profile_reactions?
        @profile_reaction_cleanup = true
        return
      end
      raise ActiveRecord::RecordNotFound if @jjaek.group_id.present?

      redirect_to root_path, alert: t("jjaeks.alerts.not_found_or_inaccessible")
      return
    end
    authorize @jjaek
  end

  def set_editable_jjaek
    @jjaek = Jjaek.find_by(id: params[:id])

    unless @jjaek
      redirect_to root_path, alert: t("jjaeks.alerts.not_found_or_inaccessible")
      return
    end

    if @jjaek.group_id.present? && !policy(@jjaek).show?
      raise ActiveRecord::RecordNotFound
    end
    authorize @jjaek
    @group = @jjaek.group
  end

  def set_destroy_jjaek
    @jjaek = Jjaek.find_by(id: params[:id])
    unless @jjaek
      redirect_to root_path, alert: t("jjaeks.alerts.not_found_or_inaccessible"), status: :see_other
      return
    end

    authorize @jjaek, :destroy?
  end

  def build_new_jjaek
    raise Pundit::NotAuthorizedError if params.key?(:book_id) || params.key?(:book_post_destination) || params.dig(:jjaek, :book_id).present?
    @group = find_jjaek_group
    raise Pundit::NotAuthorizedError if @group.present? && jjaek_target_user_id.present?
    @quoted_jjaek = find_quoted_jjaek
    return if performed?
    raise Pundit::NotAuthorizedError if params[:share_to_group].present? && @quoted_jjaek.blank?
    @share_to_group = @quoted_jjaek.present? && @quoted_jjaek.group_id.blank? &&
      (params[:share_to_group].present? || @group.present?)
    if @share_to_group
      @available_share_groups = policy(@quoted_jjaek).group_share_destinations
      ActiveRecord::Associations::Preloader.new(
        records: @available_share_groups, associations: :profile_image_attachment
      ).call
    end
    if @group && @quoted_jjaek
      expected_group = request.path_parameters[:group_id].present? ? @group.id : nil
      raise Pundit::NotAuthorizedError unless @quoted_jjaek.group_id == expected_group
    end
    @jjaek_visibility_options = jjaek_visibility_options_for(@quoted_jjaek)
    @jjaek = Jjaek.new(user: current_user, group: @group, quoted_jjaek: @quoted_jjaek,
      target_user: target_user, visibility: target_user.present? ? :book_friends : default_jjaek_visibility_for(@quoted_jjaek))

    valid_selection = true
    if params.key?(:selected_books)
      valid_selection = prepare_book_selection(flash_on_error: false)
    else
      @selected_books = []
      @selected_book_keys = []
    end
    @selected_books.each_with_index { |book, position| @jjaek.jjaek_book_attachments.build(book:, position:) }
    if !valid_selection || (@jjaek.requote? && @selected_books.any?)
      authorize @jjaek, :create?
      @jjaek.assign_attributes(jjaek_params.slice(:content, :visibility)) if action_name == "create"
      @jjaek.errors.add(:attached_books, :invalid, message: t("jjaek_books.invalid_selection"))
      render_failed_create
    end
  end

  def render_failed_create(status: :unprocessable_content)
    return render(:new, formats: :html, status:) if @quoted_jjaek.present? || action_name == "new"

    @book ||= book_composer_context
    if @book.present?
      @bookshelf_entry = current_user.bookshelf_entries.find_by(book: @book)
      @sticker_definitions = StickerDefinition.alphabetical
      @book_jjaek_form_open = true
      prepare_book_show_read_context
      render "books/show", formats: :html, status:
    elsif @group.present?
      prepare_group_show_context
      render "groups/show", formats: :html, status:
    elsif target_user.present?
      @user = target_user
      authorize @user, :show?
      prepare_profile_context
      @profile_jjaek = @jjaek
      render "users/show", formats: :html, status:
    else
      prepare_home_feed
      render "homes/show", formats: :html, status:
    end
  end

  def target_user
    return if jjaek_target_user_id.blank?

    raise Pundit::NotAuthorizedError unless jjaek_target_user_id.to_s.match?(/\A[1-9]\d*\z/)
    @target_user ||= User.find(jjaek_target_user_id)
  end

  def prepare_comments
    @comment = Comment.new(jjaek: @jjaek)
    @comments = @jjaek.comments.includes(user: { avatar_attachment: :blob }).order(created_at: :asc)
    prepare_comment_moderation(@comments)
    prepare_jjaek_card_summaries_for([ @jjaek ])
  end

  def post_return_params
    view_context.jjaek_detail_return_params(@jjaek)
  end

  def create_success_path
    # This is a return destination, never an attachment or posting-context input.
    if (book = book_composer_context)
      return root_path unless book.persisted? && @jjaek.attached_books.exists?(id: book.id)

      return book_path(book, group_id: @jjaek.group_id,
        return_to: view_context.validated_jjaek_return_path(params[:return_to]),
        tab: ("jjaeks" if params[:tab] == "jjaeks"))
    end
    return group_path(@group) if @group.present?

    target_user.present? ? root_path : jjaek_path(@jjaek, post_return_params)
  end

  def book_composer_context
    return if @jjaek.requote? || @jjaek.profile_conversation?

    book = if params[:book_context_id].to_s.match?(/\A[1-9]\d*\z/)
      Book.find_by(id: params[:book_context_id])
    elsif params[:book_context_token].is_a?(String)
      attributes = BookSearches::ResultToken.verify(params[:book_context_token], user: current_user)
      return if attributes.blank?

      @search_result_token = params[:book_context_token]
      Book.find_or_initialize_from_search(attributes)
    end
    book if book && policy(book).show?
  rescue Book::IdentityConflict
    nil
  end

  def find_jjaek_group
    path_group_id = request.path_parameters[:group_id].to_s.split("-", 2).first.presence
    form_group_id = params.dig(:jjaek, :group_id)
    quoting = params[:quoted_jjaek_id].present? || params.dig(:jjaek, :quoted_jjaek_id).present?
    if quoting && path_group_id.present? && form_group_id.present? &&
        path_group_id.to_s != form_group_id.to_s
      raise Pundit::NotAuthorizedError
    end

    group_id = path_group_id || form_group_id || (params[:group_id] unless action_name == "create")
    return if group_id.blank?
    raise Pundit::NotAuthorizedError unless group_id.to_s.match?(/\A[1-9]\d*\z/)

    policy_scope(Group).find(group_id)
  end

  def find_quoted_jjaek
    return unless jjaek_quoted_id.present?

    quoted_jjaek = policy_scope(Jjaek).find_by(id: jjaek_quoted_id)
    return quoted_jjaek if quoted_jjaek

    redirect_to root_path, alert: t("jjaeks.alerts.requote_source_unavailable")
    nil
  end

  def jjaek_quoted_id
    form_id = params.dig(:jjaek, :quoted_jjaek_id)
    url_id = params[:quoted_jjaek_id]
    if url_id.present? && params[:jjaek]&.key?(:quoted_jjaek_id) && form_id.to_s != url_id.to_s
      raise Pundit::NotAuthorizedError
    end

    quoted_id = form_id || url_id
    raise Pundit::NotAuthorizedError if quoted_id.present? && !quoted_id.to_s.match?(/\A[1-9]\d*\z/)

    quoted_id
  end

  def jjaek_target_user_id
    params.dig(:jjaek, :target_user_id)
  end

  def jjaek_params
    # JjaekPhotoChanges validates these separately; never mass assign them.
    params.require(:jjaek).except(:photo_files, :remove_photo_ids, :edit_version)
      .permit(:group_id, :content, :visibility, :quoted_jjaek_id, :target_user_id)
  end

  def update_jjaek_params
    return jjaek_params.slice(:content) if @jjaek.group.present? || @jjaek.profile_conversation?

    jjaek_params.slice(:content, :visibility)
  end

  def destroy_success_path(group)
    return root_path if group.blank?
    return group_path(group) if policy(group).show?

    groups_path
  end

  def jjaek_visibility_options_for(quoted_jjaek)
    return Jjaek.visibilities.keys unless quoted_jjaek&.book_friends?

    %w[book_friends private_jjaek]
  end

  def default_jjaek_visibility_for(quoted_jjaek)
    return :book_friends if quoted_jjaek&.book_friends?

    :public_jjaek
  end

  def notify_jjaek_created
    Notification.notify_profile_jjaek_created(@jjaek)
    Notification.notify_requote_created(@jjaek) if @jjaek.requote?
  end
end
