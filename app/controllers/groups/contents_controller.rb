module Groups
  class ContentsController < ApplicationController
    before_action :set_group

    def index
      authorize @group, :view_content_inventory?

      @content_section = permitted_content_section
      @content_filter_params = params.permit(:content_q, :content_status, :content_sort)
      @content_status = params[:content_status] if %w[active hidden deleted].include?(params[:content_status])
      @content_sort = %w[recent oldest].include?(params[:content_sort]) ? params[:content_sort] : "recent"
      @thread_page = ContentThreadQuery.new(
        group: @group,
        jjaek_scope: @group.jjaeks.preload(quoted_jjaek: %i[group user]),
        comment_scope: Comment.where(jjaek_id: @group.jjaeks.select(:id)),
        content_section: @content_section,
        params:
      ).call
      @content_threads = @thread_page.records
      @moderation_return_params = GroupContentReturnContext.filter_params(params).merge(return_to: "group_content")
      roots = @content_threads.map(&:root).uniq
      @direct_linkable_roots = roots.to_h { |root| [ root.id, policy(root).show? ] }
      @requote_sources = readable_requote_sources(@content_threads.flat_map(&:entries).grep(Jjaek))
    end

    private

    def set_group
      @group = Group.find(params[:id])
    end

    def readable_requote_sources(roots)
      sources = roots.reject(&:deleted?).filter_map(&:quoted_jjaek).index_by(&:id)
      return {} if sources.empty?

      readable_ids = policy_scope(Jjaek).where(id: sources.keys, deleted_at: nil, hidden_at: nil).ids
      sources.slice(*readable_ids)
    end

    def permitted_content_section
      section = params[:content].to_s
      %w[group requote comments].include?(section) ? section : "all"
    end
  end
end
