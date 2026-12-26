module Admin
  class ClassroomInventoryQuery
    SORTS = { "recent" => { created_at: :desc, id: :desc }, "oldest" => { created_at: :asc, id: :asc }, "name" => { name: :asc, id: :asc } }.freeze

    def initialize(scope, params)
      @scope = scope
      @params = params
    end

    def call
      term = @params[:q].to_s.strip
      classrooms = @scope
      if term.present?
        classrooms = classrooms.where("classrooms.name ILIKE ?", "%#{Classroom.sanitize_sql_like(term)}%")
      end

      apply_status_filter(classrooms).order(SORTS.fetch(@params[:sort].to_s, SORTS.fetch("recent")))
    end

    private

    def apply_status_filter(classrooms)
      status = @params[:status]
      case status
      when "active"
        classrooms.where(lifecycle_status: :active, operation_suspended_at: nil)
      when "suspended"
        classrooms.where(lifecycle_status: :active).where.not(operation_suspended_at: nil)
      else
        Classroom.lifecycle_statuses.key?(status) ? classrooms.where(lifecycle_status: status) : classrooms
      end
    end
  end
end
