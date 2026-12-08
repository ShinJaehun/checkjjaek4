class ManagedAnnouncementsController < ApplicationController
  before_action :set_context
  before_action :set_announcement, only: %i[show edit update publish withdraw]
  helper_method :management_context

  def index
    @announcement = announcements.build
    load_announcements
  end

  def show
  end

  def new
    @announcement = announcements.build
  end

  def create
    @announcement = announcements.build(announcement_params.merge(author: current_user))
    if with_management_lock { @announcement.save }
      redirect_to_management(:created)
    else
      load_announcements
      render :index, formats: :html, status: :unprocessable_content
    end
  end

  def edit
    raise Pundit::NotAuthorizedError if @announcement.withdrawn?
  end

  def update
    result = with_management_lock do
      @announcement.with_lock do
        raise Pundit::NotAuthorizedError if @announcement.withdrawn?

        submitted = params[:announcement]
        next :conflict unless submitted.is_a?(ActionController::Parameters)

        submitted = submitted.permit(:title, :body, :edit_version)
        next :conflict if submitted.delete(:edit_version).to_s != @announcement.edit_version.to_s

        @announcement.update(submitted)
      end
    end
    case result
    when :conflict
      redirect_to polymorphic_path([ management_context, :managed, @announcement ]),
                  alert: t("content_edit.conflict"), status: :see_other
    when true
      redirect_to_management(:updated)
    else
      render :edit, formats: :html, status: :unprocessable_content
    end
  end

  def publish
    if with_management_lock { @announcement.publish! }
      redirect_to_management(:published)
    else
      redirect_to management_path, alert: t("announcements.management.invalid_transition"), status: :see_other
    end
  end

  def withdraw
    if with_management_lock { @announcement.withdraw! }
      redirect_to_management(:withdrawn)
    else
      redirect_to management_path, alert: t("announcements.management.invalid_transition"), status: :see_other
    end
  end

  private

  def set_context
    group_id = request.path_parameters[:group_id]
    @group = Group.find(group_id) if group_id
    authorize Announcement.new(group: @group), :manage?
  end

  def set_announcement
    @announcement = announcements.find(params[:id])
  end

  def load_announcements
    @announcement_page = Admin::InventoryPage.new(
      announcements.order(created_at: :desc, id: :desc), page: params[:page]
    )
    @announcements = @announcement_page.records
  end

  def announcements
    @group ? @group.announcements : Announcement.where(group_id: nil)
  end

  def with_management_lock
    with_active_user_lock do
      @group&.lock!
      authorize Announcement.new(group: @group), :manage?
      yield
    end
  end

  def announcement_params
    params.expect(announcement: %i[title body])
  end

  def management_context
    @group || :admin
  end

  def management_path
    polymorphic_path([ management_context, :managed, Announcement ])
  end

  def redirect_to_management(notice)
    redirect_to management_path, notice: t("announcements.management.#{notice}"), status: :see_other
  end
end
