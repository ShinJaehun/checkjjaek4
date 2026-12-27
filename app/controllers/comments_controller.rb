class CommentsController < ApplicationController
  include CommentModerationHistory
  include ContentHistoryContext

  COMMENTS_CONTEXTS = %w[detail home profile book book_friend group].freeze

  before_action :set_readable_jjaek, except: :destroy
  before_action :set_destroy_jjaek, only: :destroy
  before_action :set_comments_context, only: %i[index create update destroy]
  before_action :set_update_comment, only: :update
  before_action :set_destroy_comment, only: :destroy
  rate_limit to: 30, within: 5.minutes, by: -> { current_user.id },
             with: :comment_rate_limit_exceeded, only: :create

  def index
    @comments_panel_closed = inline_comments_context? && params[:panel_state] == "closed"
    prepare_comments_panel(comment: Comment.new(jjaek: @jjaek))

    respond_to do |format|
      format.turbo_stream
      format.html { redirect_to jjaek_path(@jjaek, anchor: helpers.comments_panel_dom_id(@jjaek)) }
    end
  end

  def create
    saved = with_active_user_lock do
      @jjaek.with_reaction_lock do
        @comment = Comment.new(comment_params.merge(jjaek: @jjaek, user: current_user))
        authorize @comment
        @comment.save
      end
    end

    if saved
      Notification.notify_comment_created(@comment)
      @jjaek.reload
      prepare_comments_panel(comment: Comment.new(jjaek: @jjaek))

      respond_to do |format|
        format.turbo_stream { flash.now[:notice] = t("comments.notices.created") }
        format.html { redirect_to jjaek_path(@jjaek), notice: t("comments.notices.created") }
      end
    else
      prepare_comments_panel(comment: @comment)
      respond_to do |format|
        format.turbo_stream { render :create, status: :unprocessable_content }
        format.html do
          prepare_jjaek_detail_context
          render "jjaeks/show", status: :unprocessable_content
        end
      end
    end
  end

  def update
    result = if @jjaek.group
      @jjaek.group.with_lock { update_locked_comment }
    else
      update_locked_comment
    end
    if result == :conflict
      redirect_to jjaek_path(@jjaek, anchor: helpers.dom_id(@comment)),
                  alert: t("content_edit.conflict"), status: :see_other
      return
    end

    editing_comment = @comment if result == false
    prepare_comments_panel(comment: Comment.new(jjaek: @jjaek), editing_comment:)
    if result
      respond_to do |format|
        format.turbo_stream { flash.now[:notice] = t("comments.notices.updated") }
        format.html { redirect_to jjaek_path(@jjaek), notice: t("comments.notices.updated") }
      end
    else
      respond_to do |format|
        format.turbo_stream { render :update, status: :unprocessable_content }
        format.html do
          prepare_jjaek_detail_context
          render "jjaeks/show", status: :unprocessable_content
        end
      end
    end
  end

  def destroy
    authorize @comment
    @comment.destroy!

    if params[:return_to] == "group_restricted_content" && @jjaek.group.present? && policy(@jjaek.group).cleanup_content?
      redirect_to group_cleanup_return_path(@jjaek.group, default_content: "comments"), notice: t("comments.notices.destroyed"), status: :see_other
      return
    end

    unless policy(@jjaek).show?
      destination = if policy(@jjaek).cleanup_profile_reactions?
        jjaek_path(@jjaek)
      else
        @jjaek.group_id.present? ? groups_path : root_path
      end
      redirect_to destination, notice: t("comments.notices.destroyed"), status: :see_other
      return
    end

    @jjaek.reload
    prepare_comments_panel(comment: Comment.new(jjaek: @jjaek))

    respond_to do |format|
      format.turbo_stream { flash.now[:notice] = t("comments.notices.destroyed") }
      format.html { redirect_to jjaek_path(@jjaek), notice: t("comments.notices.destroyed") }
    end
  end

  private

  def update_locked_comment
    @comment.with_lock do
      @comment.jjaek = @jjaek.reload
      authorize @jjaek, :show?
      authorize @comment

      submitted = params[:comment]
      next :conflict unless submitted.is_a?(ActionController::Parameters)

      submitted = submitted.permit(:content, :edit_version)
      next :conflict if submitted.delete(:edit_version).to_s != @comment.edit_version.to_s

      @comment.update(submitted)
    end
  end

  def prepare_jjaek_detail_context
    prepare_jjaek_like_summaries_for([ @jjaek ])
    prepare_current_reading_states_for([ @jjaek ])
    prepare_visible_requote_counts_for([ @jjaek ])
  end

  def comment_rate_limit_exceeded
    message = t("comments.alerts.rate_limited")
    respond_to do |format|
      format.turbo_stream { render_content_rate_limit_flash(message) }
      format.html do
        @comment = Comment.new(comment_params.merge(jjaek: @jjaek, user: current_user))
        prepare_comments_panel(comment: @comment)
        prepare_jjaek_detail_context
        flash.now[:alert] = message
        render "jjaeks/show", status: :too_many_requests
      end
    end
  end

  def set_readable_jjaek
    @jjaek = Jjaek.find(params[:jjaek_id])
    raise ActiveRecord::RecordNotFound if @jjaek.group_id.present? && !policy(@jjaek).show?

    authorize @jjaek, :show?
  end

  def set_destroy_jjaek
    @jjaek = Jjaek.find(params[:jjaek_id])
  end

  def set_update_comment
    @comment = @jjaek.comments.find_by(id: params[:id])
    return if @comment

    redirect_to jjaek_path(@jjaek), alert: t("comments.alerts.stale_action"), status: :see_other
  end

  def set_destroy_comment
    @comment = @jjaek.comments.find_by(id: params[:id])
    return if @comment

    redirect_path = if policy(@jjaek).show? || policy(@jjaek).cleanup_profile_reactions?
      jjaek_path(@jjaek)
    else
      @jjaek.group_id.present? ? groups_path : root_path
    end
    redirect_to redirect_path, alert: t("comments.alerts.stale_action"), status: :see_other
  end

  def set_comments_context
    requested_context = params[:comments_context].presence || default_comments_context

    unless COMMENTS_CONTEXTS.include?(requested_context)
      set_detail_comments_context
      return
    end

    case requested_context
    when "profile"
      set_profile_comments_context
    when "book"
      set_book_comments_context
    when "book_friend"
      set_book_comments_context
      @comments_context = :book_friend if @comments_context == :book
    when "group"
      set_group_comments_context
    else
      @comments_context = requested_context.to_sym
    end
  end

  def prepare_comments_panel(comment:, editing_comment: nil)
    @comments = @jjaek.comments.includes(user: { avatar_attachment: :blob }).order(created_at: :asc)
    if editing_comment.present?
      @comments = @comments.map { |record| record.id == editing_comment.id ? editing_comment : record }
    end
    @comment = comment
    prepare_comment_moderation(@comments)
    prepare_jjaek_comment_counts_for([ @jjaek ])
  end

  def default_comments_context
    action_name == "index" ? "home" : "detail"
  end

  def set_detail_comments_context
    @comments_context = :detail
    @comments_profile_user = nil
    @comments_book = nil
  end

  def set_profile_comments_context
    @comments_profile_user = User.find_by(id: params[:profile_user_id])
    return set_detail_comments_context if @comments_profile_user.blank?

    @comments_context = :profile
    @comments_book = nil
  end

  def set_book_comments_context
    @comments_book = Book.find_by(id: params[:book_id])
    return set_detail_comments_context if @comments_book.blank?
    return set_detail_comments_context unless @jjaek.attached_books.exists?(id: @comments_book.id)

    @comments_context = :book
    @comments_profile_user = nil
  end

  def set_group_comments_context
    return set_detail_comments_context if @jjaek.group_id.blank?

    @comments_context = :group
    @comments_profile_user = nil
    @comments_book = nil
  end

  def inline_comments_context?
    %i[home profile book book_friend group].include?(@comments_context)
  end

  def comment_params
    params.require(:comment).permit(:content)
  end
end
