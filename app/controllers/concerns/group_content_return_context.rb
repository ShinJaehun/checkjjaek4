module GroupContentReturnContext
  FILTER_KEYS = %i[content content_q content_status content_sort all_page].freeze
  ADMIN_FILTER_KEYS = [ *FILTER_KEYS, :per_page ].freeze
  INVENTORY_KEYS = %i[q group_type status operation_status sort page per_page].freeze

  def self.filter_params(params)
    params.permit(*FILTER_KEYS).to_h.compact_blank
  end

  def self.admin_inventory_params(params)
    params.slice(*INVENTORY_KEYS).permit(*INVENTORY_KEYS).to_h
  end

  def self.admin_activity_params(params)
    filters = params.slice(*ADMIN_FILTER_KEYS, :inventory)
      .permit(*ADMIN_FILTER_KEYS, inventory: INVENTORY_KEYS).to_h
    # Older activity links passed the inventory filters at the top level.
    inventory = filters.fetch(:inventory) { admin_inventory_params(params).except(:per_page) }
    filters.merge(inventory.present? ? { inventory: } : {})
  end

  def self.admin_detail_params(params)
    activity = admin_activity_params(params)
    return activity if activity.slice(*FILTER_KEYS).present?

    inventory = params.key?(:inventory) ? activity[:inventory] : admin_inventory_params(params)
    inventory.present? ? { inventory: } : {}
  end

  private

  def prepare_moderation_detail_return(default_path:)
    @return_context_params = view_context.jjaek_detail_return_params(@jjaek)
    @return_path = jjaek_path(@jjaek, @return_context_params.merge(anchor: URI.parse(default_path).fragment))
  end

  def prepare_group_content_return(default_path:)
    prepare_moderation_detail_return(default_path: default_path)
    return unless params[:return_to] == "group_content" && @jjaek.group.present?

    filters = GroupContentReturnContext.filter_params(params)
    @inventory_back_label = "content_inventory.actions.back_to_management"
    @return_context_params = filters.merge(return_to: "group_content")
    @return_path = content_group_path(@jjaek.group, filters)
  end

  def prepare_admin_group_content_return(default_path:)
    prepare_moderation_detail_return(default_path:)
    return unless params[:return_to] == "admin_group_content" && @jjaek.group && policy(@jjaek.group).view_admin_details?

    filters = GroupContentReturnContext.admin_activity_params(params)
    @inventory_back_label = "content_inventory.actions.back_to_activity"
    @return_context_params = filters.merge(return_to: "admin_group_content")
    @return_path = content_admin_group_path(@jjaek.group, filters)
  end

  def moderation_notice(action, detail_key:)
    t(@inventory_back_label ? "content_inventory.notices.#{action}" : detail_key)
  end
end
