class LikesController < ApplicationController
  before_action :set_jjaek
  rate_limit to: 60, within: 5.minutes, by: -> { current_user.id },
             with: :like_rate_limit_exceeded, only: %i[create destroy]

  def create
    saved = with_active_user_lock do
      @jjaek.with_reaction_lock do
        @like = @jjaek.likes.find_or_initialize_by(user: current_user)
        authorize @like
        @like.persisted? || @like.save
      end
    end

    if saved
      @jjaek.reload
      respond_to do |format|
        format.turbo_stream { prepare_jjaek_like_summaries_for([ @jjaek ]) }
        format.html { redirect_back fallback_location: root_path, notice: t("likes.notices.created") }
      end
    else
      redirect_back fallback_location: root_path, alert: @like.errors.full_messages.to_sentence
    end
  end

  def destroy
    destroyed = with_active_user_lock do
      @jjaek.with_reaction_lock do
        @like = @jjaek.likes.find_by(user: current_user)
        if @like
          authorize @like
          @like.destroy!
        end
      end
    end

    unless destroyed
      redirect_back fallback_location: root_path, alert: t("likes.alerts.not_found")
      return
    end

    unless policy(@jjaek).show?
      destination = policy(@jjaek).cleanup_profile_reactions? ? jjaek_path(@jjaek) : root_path
      redirect_to destination, notice: t("likes.notices.destroyed"), status: :see_other
      return
    end

    @jjaek.reload
    respond_to do |format|
      format.turbo_stream { prepare_jjaek_like_summaries_for([ @jjaek ]) }
      format.html { redirect_back fallback_location: root_path, notice: t("likes.notices.destroyed") }
    end
  end

  private

  def like_rate_limit_exceeded
    message = t("likes.alerts.rate_limited")
    respond_to do |format|
      format.turbo_stream { render_content_rate_limit_flash(message) }
      format.html { render html: helpers.tag.p(message), layout: true, status: :too_many_requests }
    end
  end

  def set_jjaek
    @jjaek = Jjaek.find_by(id: params[:jjaek_id])
    unless @jjaek
      redirect_to root_path, alert: t("jjaeks.alerts.not_found_or_inaccessible"), status: :see_other
      return
    end

    return if action_name == "destroy" && policy(@jjaek).cleanup_profile_reactions?

    authorize @jjaek, :show?
  end
end
