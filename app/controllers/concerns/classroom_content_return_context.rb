module ClassroomContentReturnContext
  INVENTORY_KEYS = %i[q status sort per_page page].freeze

  def self.filter_params(params)
    keys = ClassroomContentThreadQuery::FILTER_KEYS
    params.slice(*keys, :inventory).permit(*keys, inventory: INVENTORY_KEYS).to_h.compact_blank
  end
end
