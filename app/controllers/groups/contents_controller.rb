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
        viewer: current_user,
        jjaek_scope: @group.jjaeks.preload(quoted_jjaek: %i[group user]),
        comment_scope: Comment.where(jjaek_id: @group.jjaeks.select(:id)),
        content_section: @content_section,
        params:
      ).call
      @content_threads = @thread_page.records
      @moderation_return_params = GroupContentReturnContext.filter_params(params).merge(return_to: "group_content")
      entries = @content_threads.flat_map(&:entries)
      readable_group = policy(@group).read_jjaeks?
      @content_original_visibility = entries.index_with do |record|
        !record.hidden? || (readable_group && policy(record).view_original_content?)
      end
      roots = @content_threads.map(&:root).uniq
      @direct_linkable_roots = roots.to_h { |root| [ root.id, policy(root).show? ] }
      @requote_sources = readable_requote_sources(entries.grep(Jjaek))
      @requote_source_hides = ModerationAction.current_hides("Jjaek", @requote_sources.values.select(&:hidden?).map(&:id))
    end

    private

    def set_group
      @group = Group.find(params[:id])
    end

    def readable_requote_sources(roots)
      requotes = roots.select { |root| !root.deleted? && root.quoted_jjaek.present? }
      sources = requotes.map(&:quoted_jjaek).index_by(&:id)
      return {} if sources.empty?

      readable_ids = policy_scope(Jjaek).where(id: sources.keys, deleted_at: nil, hidden_at: nil).ids
      readable_sources = sources.slice(*readable_ids)
      requotes.each do |root|
        if policy(root).view_managed_hidden_quoted_source?
          readable_sources[root.quoted_jjaek_id] = root.quoted_jjaek
        end
      end
      readable_sources
    end

    def permitted_content_section
      section = params[:content].to_s
      %w[group requote comments].include?(section) ? section : "all"
    end
  end
end
