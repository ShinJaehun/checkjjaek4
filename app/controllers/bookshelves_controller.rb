class BookshelvesController < ApplicationController
  include LibraryBookshelfContext

  before_action :set_bookshelf, only: :update

  def create
    saved = with_active_user_lock do
      @bookshelf = current_user.bookshelves.build(bookshelf_params)
      @bookshelf.is_default = false
      authorize @bookshelf
      @bookshelf.save
    end

    if saved
      redirect_to bookshelf_redirect_path(@bookshelf.id),
                  notice: t("bookshelves.notices.created", bookshelf_name: @bookshelf.name)
    else
      @bookshelf_management_modal_mode = "create"
      render_library_after_failure(new_bookshelf: @bookshelf)
    end
  end

  def update
    authorize @bookshelf

    if @bookshelf.update(bookshelf_params)
      redirect_to bookshelf_redirect_path(@bookshelf.id),
                  notice: t("bookshelves.notices.updated", bookshelf_name: @bookshelf.name)
    else
      @bookshelf_management_modal_mode = "edit"
      render_library_after_failure(selected_bookshelf_id: @bookshelf.id, managed_bookshelf: @bookshelf)
    end
  end

  def destroy
    result = with_active_user_lock do
      @bookshelf = Bookshelf.find_by(id: params[:id])
      next :stale_action unless @bookshelf
      next :default_destroy_denied if @bookshelf.is_default? && @bookshelf.user_id == current_user.id

      authorize @bookshelf
      next :not_empty if @bookshelf.bookshelf_entries.exists?

      @bookshelf.destroy ? :destroyed : :destroy_failed
    end

    case result
    when :destroyed
      redirect_to bookshelf_redirect_path(fallback_bookshelf_after_destroy&.id),
                  notice: t("bookshelves.notices.destroyed", bookshelf_name: @bookshelf.name),
                  status: :see_other
    when :stale_action
      redirect_to_stale_bookshelf
    else
      redirect_to bookshelf_redirect_path(@bookshelf.id),
                  alert: @bookshelf.errors.full_messages.to_sentence.presence || t("bookshelves.alerts.#{result}"),
                  status: :see_other
    end
  rescue ActiveRecord::InvalidForeignKey
    redirect_to bookshelf_redirect_path(@bookshelf.id), alert: t("bookshelves.alerts.destroy_failed"), status: :see_other
  end

  def reorder
    authorize Bookshelf, :reorder?
    with_active_user_lock do
      Bookshelf.reorder_for!(user: current_user, ordered_ids: params[:bookshelf_ids], previous_ids: params[:previous_bookshelf_ids])
    end
    respond_to_bookshelf_reorder
  rescue Bookshelf::InvalidOrder, ActiveRecord::RecordInvalid, ActiveRecord::StaleObjectError
    respond_to_bookshelf_reorder(alert: t("bookshelves.alerts.order_failed"), status: :unprocessable_content)
  end

  private

  def set_bookshelf
    @bookshelf = Bookshelf.find_by(id: params[:id])
    return if @bookshelf

    redirect_to_stale_bookshelf
  end

  def redirect_to_stale_bookshelf
    redirect_to user_library_path(current_user), alert: t("bookshelves.alerts.stale_action"), status: :see_other
  end

  def respond_to_bookshelf_reorder(alert: nil, status: :ok)
    respond_to do |format|
      format.turbo_stream { render_bookshelf_order(alert:, status:) }
      format.html do
        context = params.permit(:bookshelf_id, :sort, :library_tab, :notes_page).to_h.symbolize_keys
        redirect_to user_library_path(current_user, **context), alert:, status: :see_other
      end
    end
  end

  def render_bookshelf_order(alert: nil, status: :ok)
    @user = current_user
    bookshelves = @user.bookshelves.default_first.to_a
    selected_bookshelf = selected_library_bookshelf(bookshelves, params[:bookshelf_id])
    bookshelf_sort = library_bookshelf_sort
    notes_page = Integer(params[:notes_page], exception: false)
    library_tab_options = notes_page ? { library_tab: "bookshelves", notes_page: } : {}
    context = { bookshelf_id: selected_bookshelf&.id, sort: bookshelf_sort, **library_tab_options }

    render turbo_stream: [
      turbo_stream.replace("library-bookshelf-order-list", partial: "users/libraries/bookshelf_order_list",
                           locals: { bookshelves:, context:, alert:, saved: status == :ok }),
      turbo_stream.replace("library-bookshelf-navigation", partial: "users/libraries/bookshelf_navigation",
                           locals: { user: @user, bookshelves:, selected_bookshelf:, bookshelf_sort:, library_tab_options:,
                                     bookshelf_entry_counts: @user.bookshelf_entries.group(:bookshelf_id).count })
    ], status:
  end

  def bookshelf_params
    params.fetch(:bookshelf, {}).permit(:name, :visibility, :color_key)
  end

  def render_library_after_failure(**options)
    @user = current_user
    prepare_library_bookshelf(**options)
    render "users/libraries/show", status: :unprocessable_content
  end

  def fallback_bookshelf_after_destroy
    current_user.bookshelves.default_first.first
  end

  def bookshelf_redirect_path(bookshelf_id)
    user_library_path(current_user, bookshelf_id: bookshelf_id)
  end
end
