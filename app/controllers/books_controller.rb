class BooksController < ApplicationController
  include BookShowContext
  include BookSelection

  before_action :prepare_feed_response_format, only: :show
  before_action :set_book, only: :show

  def lookup
    authorize :book_search, :show?
    @group = find_group_context
    authorize @group, :create_jjaek? if @group.present?
    attributes = BookSearches::ResultToken.verify(params[:search_result_token], user: current_user)
    return redirect_to_invalid_search_result if attributes.blank?

    @book = Book.find_or_initialize_from_search(attributes)
    authorize @book, :show?
    return redirect_to_invalid_search_result if @book.invalid?
    return redirect_to book_path(@book, group_id: @group&.id, return_to: view_context.validated_jjaek_return_path(params[:return_to])) if @book.persisted?

    @search_result_token = params[:search_result_token]
    prepare_book_write_context
    prepare_book_show_read_context
    render :show
  rescue Book::IdentityConflict
    redirect_to book_search_path(group_id: @group&.id), alert: t("book_search.errors.identity_conflict")
  end

  def show
    @group = find_group_context
    can_manage_reading = policy(BookshelfEntry).index?
    authorize @group, (can_manage_reading ? :create_jjaek? : :read_jjaeks?) if @group.present?
    if can_manage_reading && !feed_page_request?
      @bookshelf_entry = current_user.bookshelf_entries.find_by(book: @book)
      prepare_book_write_context
    end
    prepare_book_show_read_context(feed_only: feed_page_request?)
    if feed_page_request?
      render_feed_page(context: :book, next_url: @feed_next_url)
    end
  end

  private

  def prepare_book_write_context
    authorize @bookshelf_entry if @bookshelf_entry
    @jjaek = Jjaek.new(user: current_user, group: @group)
    authorize @jjaek, :show?
    @selected_books = [ @book ]
    @selected_book_keys = [ @book.persisted? ? @book.id.to_s : cache_external_book(@search_result_token) ]
    @sticker_definitions = StickerDefinition.alphabetical
  end

  def set_book
    @book = Book.find(params[:id])
    authorize @book, :show?
  end

  def find_group_context
    return if params[:group_id].blank?

    policy_scope(Group).find(params[:group_id])
  end

  def redirect_to_invalid_search_result
    redirect_to book_search_path(group_id: @group&.id), alert: t("book_search.errors.invalid_result")
  end
end
