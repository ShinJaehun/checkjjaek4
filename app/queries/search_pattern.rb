class SearchPattern
  def self.contains(term, name: "q")
    pattern = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
    # A named bind lets Active Record apply the search parameter's log filter.
    ActiveRecord::Relation::QueryAttribute.new(name, pattern, ActiveRecord::Type::String.new)
  end
end
