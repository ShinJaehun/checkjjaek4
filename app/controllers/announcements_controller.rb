class AnnouncementsController < ApplicationController
  before_action :set_group

  def index
    authorize Announcement.new(group: @group)
    announcements = readable_announcements.recently_published
    unless @group
      @filter = %w[system group].find { |filter| filter == params[:filter] } || "all"
      announcements = announcements.where(group_id: nil) if @filter == "system"
      announcements = announcements.where.not(group_id: nil) if @filter == "group"
    end
    @announcement_page = Admin::InventoryPage.new(announcements, page: params[:page], fixed_per_page: 20)
    @announcements = @announcement_page.records.select(:id, :group_id, :title, :published_at)
      .includes(group: :profile_image_attachment)
  end

  def show
    @announcement = readable_announcements.find(params[:id])
    authorize @announcement
  end

  private

  def set_group
    group_id = request.path_parameters[:group_id]
    @group = Group.find(group_id) if group_id
  end

  def readable_announcements
    policy_scope(@group ? @group.announcements : Announcement)
  end
end
