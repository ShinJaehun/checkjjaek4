module Classrooms
  class MyContentHistoriesController < ContentController
    def show
      authorize @classroom, :show?, policy_class: ClassroomFeedPolicy
      @actor = pundit_user
      @filters = history_filters
      @history = ClassroomContentHistoryQuery.new(readable_posts: policy_scope(@classroom.classroom_jjaeks),
                                                  actor_ids:, filters: @filters, page: params[:page]).call
    end

    private

    def history_filters
      filters = params.permit(:content, :q, :status, :sort).to_h.symbolize_keys
      filters[:content] = filters[:content].presence_in(%w[jjaeks comments])
      filters[:q] = filters[:q].to_s.strip.presence
      filters[:status] = filters[:status].presence_in(%w[active hidden deleted])
      filters[:sort] = filters[:sort].presence_in(%w[oldest])
      filters.compact
    end
  end
end
