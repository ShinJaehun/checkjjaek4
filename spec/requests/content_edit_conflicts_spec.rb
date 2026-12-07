require "rails_helper"

RSpec.describe "Content edit conflicts", type: :request do
  let(:author) { User.create!(name: "Reader", email: "content-edits@example.com", password: "password123!") }
  let(:book) { Book.create!(title: "Reading book") }
  let(:entry) { author.bookshelf_entries.create!(book:) }
  let(:note) { entry.user_book.book_notes.create!(title: "Saved title", body: "Saved note") }
  let(:jjaek) { author.jjaeks.create!(content: "Saved post") }

  before { sign_in author }

  def page
    Nokogiri::HTML(response.body)
  end

  def form_version(model)
    page.at_css("input[name='#{model}[edit_version]']")["value"]
  end

  it "rejects an edit after a title-only or Action Text body-only update and returns to the latest note" do
    origin = book_path(book)
    path = book_book_note_path(book, note, return_to: origin)

    [ { title: "Latest title" }, { body: "<strong>Latest body</strong>" } ].each do |latest|
      get path
      version = form_version(:book_note)
      patch path, params: { book_note: latest.merge(edit_version: version) }
      expect(response).to have_http_status(:see_other)
      expect(note.reload.edit_version).to eq(version.to_i + 1)

      patch path, params: { book_note: { edit_version: version, title: "Draft title", body: "<em>Draft body</em>" } }
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(path)
      follow_redirect!
      expect(page.at_css("#flash-messages [role='alert']").text).to include(I18n.t("content_edit.conflict"))
      expect(page.at_css(".book-note-title").text).to eq("Latest title")
      expect(page.at_css(".book-note-body").text.strip).to eq(latest.key?(:body) ? "Latest body" : "Saved note")
      expect(response.body).not_to include("Draft title", "Draft body")
      expect(form_version(:book_note)).to eq((version.to_i + 1).to_s)
      expect(note.reload.title).to eq("Latest title")
      expect(note.body.to_plain_text).to eq(latest.key?(:body) ? "Latest body" : "Saved note")
    end
  end

  it "rejects stale Jjaek edits after book-only, visibility-only and body-only updates" do
    latest_book = Book.create!(title: "Latest attached book")
    draft_book = Book.create!(title: "Draft attached book")
    path = jjaek_path(jjaek)
    origin = user_path(author)
    changes = [
      { selected_books: [ latest_book.id ], jjaek: {} },
      { jjaek: { visibility: :private_jjaek } },
      { jjaek: { content: "Latest post" } }
    ]

    changes.each do |change|
      get edit_jjaek_path(jjaek)
      version = form_version(:jjaek)
      patch path, params: change.merge(jjaek: change.fetch(:jjaek).merge(edit_version: version))
      expect(response).to have_http_status(:see_other)
      expect(jjaek.reload.edit_version).to eq(version.to_i + 1)
      latest_attributes = jjaek.attributes
      latest_links = jjaek.jjaek_book_attachments.reload.map(&:attributes)

      patch path, params: { return_to: origin, selected_books: [ draft_book.id ], jjaek: {
        edit_version: version, content: "Draft post", visibility: :book_friends
      } }, headers: { "Accept" => "text/vnd.turbo-stream.html, text/html", "X-Jjaek-Composer" => "true" }
      expect(response).to have_http_status(:conflict)
      expect(response.headers["X-Jjaek-Saved-Location"]).to be_nil
      expect(response.headers["X-Jjaek-Conflict-Location"]).to eq(jjaek_path(jjaek, return_to: origin))
      get response.headers.fetch("X-Jjaek-Conflict-Location")
      expect(page.at_css("#flash-messages [role='alert']").text).to include(I18n.t("content_edit.conflict"))
      expect(page.at_css("a[data-back-link]")["href"]).to eq(origin)
      expect(response.body).to include(latest_attributes.fetch("content"), latest_book.title)
      expect(response.body).not_to include("Draft post", draft_book.title)
      expect(jjaek.reload.attributes).to eq(latest_attributes)
      expect(jjaek.jjaek_book_attachments.reload.map(&:attributes)).to eq(latest_links)
    end
  end

  it "rejects omitted, malformed and future versions on both forms" do
    [ {}, { edit_version: "00" }, { edit_version: [ "0" ] }, { edit_version: "1" } ].each do |version|
      patch book_book_note_path(book, note), params: { book_note: { body: "Unexpected edit", **version } }
      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(I18n.t("content_edit.conflict"))
      expect(note.reload.body.to_plain_text).to eq("Saved note")

      patch jjaek_path(jjaek), params: { jjaek: { content: "Unexpected edit", **version } }
      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(I18n.t("content_edit.conflict"))
      expect(jjaek.reload.content).to eq("Saved post")
    end
  end

  it "keeps a requote draft after validation failure and discards it after a conflict" do
    quote = author.jjaeks.create!(quoted_jjaek: jjaek, content: "Saved quote")
    get edit_jjaek_path(quote)
    version = form_version(:jjaek)

    patch jjaek_path(quote), params: { jjaek: { content: "x" * 201, edit_version: version } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(form_version(:jjaek)).to eq(version)
    expect(page.at_css("textarea[name='jjaek[content]']").text.strip).to eq("x" * 201)
    expect(quote.reload.edit_version.to_s).to eq(version)

    patch jjaek_path(quote), params: { jjaek: { content: "Latest quote", edit_version: version } }
    expect(response).to have_http_status(:see_other)
    patch jjaek_path(quote), params: { jjaek: { content: "Draft quote", edit_version: version } }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(quote))
    follow_redirect!
    expect(page.at_css("#flash-messages [role='alert']").text).to include(I18n.t("content_edit.conflict"))
    expect(response.body).to include("Latest quote")
    expect(response.body).not_to include("Draft quote")
    expect(quote.reload.content).to eq("Latest quote")
  end

  it "rejects a requote edit opened before deletion of its source changed the saved context" do
    quote = author.jjaeks.create!(quoted_jjaek: jjaek, content: "Saved quote")
    get edit_jjaek_path(quote)
    version = form_version(:jjaek)

    delete jjaek_path(jjaek)
    expect(response).to have_http_status(:see_other)
    expect(quote.reload).to be_private_jjaek

    patch jjaek_path(quote), params: { jjaek: { content: "Stale quote", visibility: :public_jjaek, edit_version: version } }
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(quote))
    expect(flash[:alert]).to eq(I18n.t("content_edit.conflict"))
    expect(quote.reload).to have_attributes(content: "Saved quote", visibility: "private_jjaek", edit_version: version.to_i + 1)
  end
end
