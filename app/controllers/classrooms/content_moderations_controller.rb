module Classrooms
  class ContentModerationsController < ContentController
    before_action :find_target, :prepare_return_context

    def new
      authorize @target, "#{@operation}?", policy_class: ClassroomContentModerationPolicy
      @moderation_action = ModerationAction.new
      prepare_form
      @expected_action_id = @operation == "restore" ? @current_hide_action&.id : @target.moderation_actions.maximum(:id)
    end

    def create
      authorize @target, :authority, policy_class: ClassroomContentModerationPolicy
      attributes = params.require(:moderation_action).permit(:public_reason, :internal_note, :expected_action_id).to_h.symbolize_keys
      ModerateContent.new(@target, actor: current_user, operation: @operation, **attributes).call!
      redirect_to @return_path, notice: moderation_notice, status: :see_other
    rescue ModerateContent::StaleAction, ActiveRecord::RecordNotUnique
      redirect_to @return_path, alert: t("classroom_feed.moderation.stale"), status: :see_other
    rescue ActiveRecord::RecordInvalid => error
      @target.reload
      authorize @target, "#{@operation}?", policy_class: ClassroomContentModerationPolicy
      @moderation_action = ModerationAction.new(attributes.slice(:public_reason, :internal_note))
      @moderation_action.errors.copy!(error.record.errors)
      @expected_action_id = attributes[:expected_action_id]
      prepare_form
      render :new, status: :unprocessable_content
    end

    private

    def moderation_notice
      return t("classroom_feed.moderation.saved") unless @inventory_back_label

      t(@operation == "hide" ? "content_inventory.notices.hidden" : "content_inventory.notices.restored")
    end

    def find_target
      @operation = params[:operation].presence_in(%w[hide restore])
      raise ActiveRecord::RecordNotFound unless @operation

      find_jjaek
      @target = @jjaek
      if params[:comment_id]
        @target = @jjaek.comments.find(params[:comment_id])
        @target.association(:classroom_jjaek).target = @jjaek
      end
    end

    def prepare_form
      return unless @operation == "restore"

      hide = ModerationAction.current_hide_for(@target)
      allowed_authorities = ClassroomContentModerationPolicy.new(pundit_user, @target).moderation_scope
      @current_hide_action = hide if hide && allowed_authorities&.include?(hide.moderation_authority)
    end

    def prepare_return_context
      @return_path = target_path
      @return_context_params = {}
      case params[:return_to]
      when "classroom_content"
        return unless policy(@classroom).manage_content?

        filters = ClassroomContentReturnContext.filter_params(params).except(:per_page, :inventory)
        @return_path = content_classroom_path(@classroom, filters)
        @inventory_back_label = "content_inventory.actions.back_to_management"
      when "admin_classroom_content"
        return unless ClassroomFeedPolicy.new(pundit_user, @classroom).investigate?

        filters = ClassroomContentReturnContext.filter_params(params)
        @return_path = content_admin_classroom_path(@classroom, filters)
        @inventory_back_label = "content_inventory.actions.back_to_activity"
      else
        return
      end
      @return_context_params = filters.merge(return_to: params[:return_to])
    end

    def target_path
      return classroom_jjaek_path(@classroom, @jjaek) if @target == @jjaek

      classroom_jjaek_path(@classroom, @jjaek, comments: "1", anchor: helpers.dom_id(@target))
    end
  end
end
