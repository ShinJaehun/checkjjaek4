module GroupContentReturnContext
  FILTER_KEYS = %i[content content_q content_status content_sort all_page].freeze
  INVENTORY_KEYS = %i[q group_type status operation_status sort page per_page].freeze

  def self.filter_params(params)
    params.permit(*FILTER_KEYS).to_h.compact_blank
  end

  def self.admin_filter_params(params)
    keys = INVENTORY_KEYS + FILTER_KEYS
    params.slice(*keys, :inventory).permit(*keys, inventory: INVENTORY_KEYS)
  end

  private

  def prepare_moderation_detail_return(default_path:)
    @return_context_params = view_context.jjaek_detail_return_params(@jjaek)
    @return_path = jjaek_path(@jjaek, @return_context_params.merge(anchor: URI.parse(default_path).fragment))
  end

  def prepare_group_content_return(default_path:)
    @group_content_return = params[:return_to] == "group_content" && @jjaek.group.present?
    prepare_moderation_detail_return(default_path: default_path)
    return unless @group_content_return

    filters = GroupContentReturnContext.filter_params(params)
    @return_context_params = filters.merge(return_to: "group_content")
    @return_path = content_group_path(@jjaek.group, filters)
  end

  def prepare_admin_group_content_return(default_path:)
    prepare_moderation_detail_return(default_path:)
    return unless params[:return_to] == "admin_group_content" && @jjaek.group && policy(@jjaek.group).view_admin_details?

    filters = GroupContentReturnContext.admin_filter_params(params).to_h
    @return_context_params = filters.merge(return_to: "admin_group_content")
    @return_path = content_admin_group_path(@jjaek.group, filters)
  end
end
