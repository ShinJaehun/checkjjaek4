class BookNotesController < ApplicationController
  include BookShowContext

  before_action :set_user_book, only: :show
  before_action :no_store

  def show
    set_book_note
    authorize @book_note
    @edit_version = @book_note.edit_version
    prepare_note_view
    render :show, formats: :html
  end

  def create
    saved = with_active_user_lock do
      set_user_book
      @new_book_note = @user_book.book_notes.build
      authorize @new_book_note
      @new_book_note.update_content(book_note_params.slice(:title, :body), user: current_user)
    end

    if saved
      redirect_to book_path(@book, return_to: safe_return_path, tab: "reading", anchor: "book-notes"), status: :see_other
    else
      @bookshelf_entry = current_user.bookshelf_entries.find_by(book: @book)
      @jjaek = Jjaek.new(user: current_user)
      @selected_books = [ @book ]
      @selected_book_keys = [ @book.id.to_s ]
      @sticker_definitions = StickerDefinition.alphabetical
      prepare_book_show_read_context
      render "books/show", formats: :html, status: :unprocessable_content
    end
  end

  def update
    result = with_active_user_lock do
      set_user_book
      set_book_note
      authorize @book_note
      submitted = book_note_params
      attributes = submitted.slice(:title, :body)
      @edit_version = submitted[:edit_version].to_s
      @book_note.with_lock do
        next :conflict if @edit_version != @book_note.edit_version.to_s

        @book_note.update_content(attributes, user: current_user)
      end
    end

    case result
    when :conflict
      redirect_to note_path, alert: t("content_edit.conflict"), status: :see_other
    when true
      redirect_to note_path, status: :see_other
    else
      @book_note_draft = @book_note
      set_book_note
      prepare_note_view
      render :show, formats: :html, status: :unprocessable_content
    end
  end

  def destroy
    with_active_user_lock do
      set_user_book
      set_book_note
      authorize @book_note
      @book_note.destroy!
    end

    redirect_to note_back_path, status: :see_other
  end

  private

  def set_user_book
    @user_book = current_user.user_books.find_by!(book_id: params[:book_id])
    @book = @user_book.book
  end

  def set_book_note
    @book_note = current_user.user_books
      .find_by!(book_id: params[:book_id])
      .book_notes.find(params[:id])
  end

  def prepare_note_view
    @can_change_book_note = policy(@book_note).update?
    @note_bookshelf = current_user.bookshelf_entries.find_by(user_book_id: @book_note.user_book_id)&.bookshelf
    @note_back_path = note_back_path
    @note_path = note_path
  end

  def note_path
    book_book_note_path(@book, @book_note, return_to: safe_return_path, book_return_to: safe_book_return_path)
  end

  def note_back_path
    unless safe_return_path
      return book_path(@book, return_to: safe_book_return_path, tab: "reading", anchor: "book-notes")
    end

    uri = URI.parse(safe_return_path)
    options = Rack::Utils.parse_query(uri.query)
    case uri.path
    when user_library_path(current_user)
      user_library_path(current_user, options.merge("library_tab" => "notes", anchor: "book-notes"))
    when book_path(@book)
      book_path(@book, options.merge("tab" => "reading", return_to: safe_book_return_path, anchor: "book-notes"))
    else
      safe_return_path
    end
  end

  def safe_return_path
    @safe_return_path ||= view_context.validated_jjaek_return_path(params[:return_to])
  end

  def safe_book_return_path
    return if safe_return_path && URI.parse(safe_return_path).path != book_path(@book)

    path = view_context.validated_jjaek_return_path(params[:book_return_to])
    path if path && URI.parse(path).path != book_path(@book)
  end

  def book_note_params
    params.expect(book_note: %i[title body edit_version])
  end
end
