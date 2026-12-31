require "rails_helper"

RSpec.describe "Comments", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "reader@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:author) { User.create!(name: "Author", email: "author@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "댓글 책", authors_text: "저자") }
  let!(:jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: author, content: "Public jjaek") }
  let!(:comment) { jjaek.comments.create!(user:, content: "My comment") }

  it "opens, closes and updates the book panel for each book attached through the unified form" do
    second_book = Book.create!(title: "Second attached book")
    sign_in author
    [ [ book ], [ book, second_book ] ].each_with_index do |books, index|
      post jjaeks_path, params: { selected_books: books.map(&:id), jjaek: { content: "Unified panel #{index}" } }
      attached_post = author.jjaeks.find_by!(content: "Unified panel #{index}")
      expect(attached_post.attributes).not_to have_key("book_id")
      books.each do |attached_book|
        context = { comments_context: "book", book_id: attached_book.id }
        target = "comments_panel_book_#{attached_book.id}_jjaek_#{attached_post.id}"
        headers = { "Accept" => "text/vnd.turbo-stream.html" }
        get jjaek_comments_path(attached_post, context), headers: headers
        expect(response.body).to include(%(target="#{target}"), 'name="comment[content]"')
        get jjaek_comments_path(attached_post, context.merge(panel_state: "closed")), headers: headers
        expect(response.body).to include(%(target="#{target}"))
        expect(response.body).not_to include('name="comment[content]"')
        post jjaek_comments_path(attached_post), params: context.merge(comment: { content: "Unified panel comment" }), headers: headers
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(%(target="#{target}"), "Unified panel comment")
        expect(attached_post.comments.last.content).to eq("Unified panel comment")
      end
    end
  end

  it "lets a signed-in user comment on an accessible jjaek" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek), params: { comment: { content: "Nice note" } }
    }.to change(jjaek.comments, :count).by(1)

    expect(response).to redirect_to(jjaek_path(jjaek))
  end

  it "keeps a new comment on a withdrawn user's public jjaek without notifying the former author" do
    Users::WithdrawAccount.new(author, current_password: "password123!").call!
    sign_in user

    expect {
      post jjaek_comments_path(jjaek), params: { comment: { content: "Comment after withdrawal" } }
    }.to change(jjaek.comments, :count).by(1)

    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(Notification.where(recipient: author)).to be_empty
  end

  it "does not create a comment or its notification when a personal jjaek is hidden during the request" do
    moderator = User.create!(name: "Moderator", email: "comment-race-admin@example.com", password: "password123!", global_admin: true)
    sign_in user
    allow_any_instance_of(CommentsController).to receive(:set_readable_jjaek).and_wrap_original do |original|
      original.call
      Jjaeks::Hide.new(Jjaek.find(jjaek.id), actor: moderator, public_reason: "other").call!
    end

    expect {
      post jjaek_comments_path(jjaek), params: { comment: { content: "In flight" } }
    }.not_to change(Comment, :count)

    expect(jjaek.reload).to be_hidden
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(Notification.where(action: :comment_created, actor: user)).to be_empty
  end

  it "keeps the html fallback redirect when creating a comment" do
    sign_in user

    post jjaek_comments_path(jjaek), params: { comment: { content: "HTML fallback note" } }

    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:notice]).to eq(I18n.t("comments.notices.created"))
  end

  it "reports a saved comment as successful when its notification cannot be saved" do
    sign_in user
    allow(Notification).to receive(:find_or_create_by!).with(hash_including(action: :comment_created))
      .and_raise(ActiveRecord::RecordInvalid.new(Notification.new))
    allow(Rails.logger).to receive(:error).and_call_original

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "Saved despite notification failure" } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(jjaek.comments, :count).by(1)

    saved = jjaek.comments.find_by!(user:, content: "Saved despite notification failure")
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include("Saved despite notification failure", I18n.t("comments.notices.created"))
    expect(Notification.where(action: :comment_created, actor: user)).to be_empty
    expect(Rails.logger).to have_received(:error)
      .with("Content notification persistence failed action=comment_created notifiable_id=#{saved.id} error=ActiveRecord::RecordInvalid").once
  end

  it "replaces only the comments panel on turbo stream comment creation" do
    jjaek.update!(content: "JJAKE_CARD_ONLY_BODY")
    sign_in user

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "Turbo panel note" } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(jjaek.comments, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
    expect(response.body).to include("Turbo panel note")
    expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 2))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("comments.notices.created"))
    expect(response.body).to include(%(name="comment[content]"))
    expect(response.body).not_to include("JJAKE_CARD_ONLY_BODY")
  end

  it "loads the home inline comments panel on turbo stream index" do
    jjaek.update!(content: "JJAKE_CARD_INDEX_ONLY_BODY")
    sign_in user

    get jjaek_comments_path(jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(comment.content)
    expect(response.body).to include(%(name="comments_context"))
    expect(response.body).to include(%(value="home"))
    expect(response.body).to include(I18n.t("comments.actions.close_inline"))
    link = Nokogiri::HTML(response.body).at_css("#comment_action_jjaek_#{jjaek.id} a")
    expect(link["href"]).to eq(jjaek_comments_path(jjaek, comments_context: :home, panel_state: :closed))
    expect(link["aria-expanded"]).to eq("true")
    expect(response.body).not_to include("JJAKE_CARD_INDEX_ONLY_BODY")
  end

  it "closes the home inline comments panel on turbo stream index" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "home", panel_state: "closed"),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(id="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(comment.content)
    expect(response.body).not_to include(%(name="comment[content]"))
    link = Nokogiri::HTML(response.body).at_css("#comment_action_jjaek_#{jjaek.id} a")
    expect(link["href"]).to eq(jjaek_comments_path(jjaek, comments_context: :home))
    expect(link["aria-expanded"]).to eq("false")
  end

  it "ignores closed panel state outside inline comments contexts" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "detail", panel_state: "closed"),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(comment.content)
    expect(response.body).to include(%(name="comment[content]"))
  end

  it "redirects html comments index requests to the detail comments panel anchor" do
    sign_in user

    get jjaek_comments_path(jjaek)

    expect(response).to redirect_to("#{jjaek_path(jjaek)}#comments_panel_jjaek_#{jjaek.id}")
  end

  it "replaces the home comments panel on turbo stream comment creation with home context" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "Home panel note" }, comments_context: "home" },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(jjaek.comments, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(id="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).to include("Home panel note")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  it "loads the profile inline comments panel on turbo stream index" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "profile", profile_user_id: author.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_profile_#{author.id}_jjaek_#{jjaek.id}"))
    expect(response.body).to include(comment.content)
    expect(response.body).to include(%(name="profile_user_id"))
    expect(response.body).to include(%(value="#{author.id}"))
  end

  it "replaces the profile comments panel on turbo stream comment creation with profile context" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "Profile panel note" }, comments_context: "profile", profile_user_id: author.id },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(jjaek.comments, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_profile_#{author.id}_jjaek_#{jjaek.id}"))
    expect(response.body).to include("Profile panel note")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  it "replaces the profile comments panel on turbo stream comment deletion with profile context" do
    comment.update!(content: "PROFILE_COMMENT_TO_DELETE_BODY")
    sign_in user

    expect {
      delete jjaek_comment_path(jjaek, comment),
             params: { comments_context: "profile", profile_user_id: author.id },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Comment, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_profile_#{author.id}_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("PROFILE_COMMENT_TO_DELETE_BODY")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  it "loads the book inline comments panel on turbo stream index" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "book", book_id: book.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_book_#{book.id}_jjaek_#{jjaek.id}"))
    expect(response.body).to include(comment.content)
    expect(response.body).to include(%(name="book_id"))
    expect(response.body).to include(%(value="#{book.id}"))
  end

  it "uses a separate book friend comments panel and validates its book" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "book_friend", book_id: book.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include(%(target="comments_panel_book_friend_#{book.id}_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(value="book_friend"))

    other_book = Book.create!(title: "다른 책", authors_text: "저자")
    get jjaek_comments_path(jjaek, comments_context: "book_friend", book_id: other_book.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("comments_panel_book_friend_#{other_book.id}_jjaek_#{jjaek.id}")
  end

  it "replaces the book comments panel on turbo stream comment creation with book context" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "Book panel note" }, comments_context: "book", book_id: book.id },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(jjaek.comments, :count).by(1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_book_#{book.id}_jjaek_#{jjaek.id}"))
    expect(response.body).to include("Book panel note")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  it "replaces the book comments panel on turbo stream comment deletion with book context" do
    comment.update!(content: "BOOK_COMMENT_TO_DELETE_BODY")
    sign_in user

    expect {
      delete jjaek_comment_path(jjaek, comment),
             params: { comments_context: "book", book_id: book.id },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Comment, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_book_#{book.id}_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("BOOK_COMMENT_TO_DELETE_BODY")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  %w[book book_friend].each do |requested_context|
    context "when submitting from the #{requested_context} panel" do
      let(:other_context) { requested_context == "book" ? "book_friend" : "book" }
      let(:panel_id) { "comments_panel_#{requested_context}_#{book.id}_jjaek_#{jjaek.id}" }
      let(:other_panel_id) { "comments_panel_#{other_context}_#{book.id}_jjaek_#{jjaek.id}" }
      let(:stream_headers) { { "Accept" => "text/vnd.turbo-stream.html" } }
      let(:context_params) { { comments_context: requested_context, book_id: book.id } }

      before { sign_in user }

      %w[create update destroy].each do |operation|
        it "refreshes only the requested comments panel after #{operation} and preserves the other draft" do
          page = Nokogiri::HTML.fragment("")
          [ requested_context, other_context ].each do |panel_context|
            get jjaek_comments_path(jjaek, comments_context: panel_context, book_id: book.id), headers: stream_headers
            panel_html = Nokogiri::HTML.fragment(response.body).at_css("template").inner_html
            page.add_child(Nokogiri::HTML.fragment(panel_html))
          end
          own_draft = page.at_css("##{panel_id} > div:last-child textarea")
          other_draft = page.at_css("##{other_panel_id} > div:last-child textarea")
          other_list = page.at_css("##{other_panel_id}_list").inner_html
          own_draft.content = "Submitted draft"
          other_draft.content = "Unsubmitted draft"

          case operation
          when "create"
            expect {
              post jjaek_comments_path(jjaek), params: context_params.merge(comment: { content: "Synced comment" }), headers: stream_headers
            }.to change(jjaek.comments, :count).by(1)
          when "update"
            patch jjaek_comment_path(jjaek, comment), params: context_params.merge(comment: { content: "Synced comment", edit_version: comment.edit_version }), headers: stream_headers
            expect(comment.reload.content).to eq("Synced comment")
          when "destroy"
            expect {
              delete jjaek_comment_path(jjaek, comment), params: context_params, headers: stream_headers
            }.to change(jjaek.comments, :count).by(-1)
          end

          expect(response).to have_http_status(:ok)
          streams = Nokogiri::HTML.fragment(response.body).css("turbo-stream")
          panel_stream = streams.find { |stream| stream["target"] == panel_id }
          expect(panel_stream["action"]).to eq("replace")
          expect(streams.map { |stream| stream["target"] }).not_to include(other_panel_id, "#{other_panel_id}_list")
          expect(streams.css("template ##{other_panel_id}_list")).to be_empty
          if operation == "update"
            expect(streams.map { |stream| stream["target"] }).not_to include(
              "comment_action_jjaek_#{jjaek.id}", "book_friend_comment_action_jjaek_#{jjaek.id}"
            )
          else
            target = requested_context == "book" ? "comment_action" : "book_friend_comment_action"
            other_target = requested_context == "book" ? "book_friend_comment_action" : "comment_action"
            action = streams.find { |stream| stream["target"] == "#{target}_jjaek_#{jjaek.id}" }
            expect(action["action"]).to eq("replace")
            expect(streams.map { |stream| stream["target"] }).not_to include("#{other_target}_jjaek_#{jjaek.id}")
            link = action.at_css("a")
            expect(link["href"]).to eq(jjaek_comments_path(jjaek, context_params.merge(panel_state: :closed)))
            expect(link["data-turbo-stream"]).to eq("true")
            expect(link["aria-expanded"]).to eq("true")
            expect(link["aria-controls"]).to eq(panel_id)
            expect(link.text).to eq(I18n.t("jjaeks.meta.comments", count: operation == "create" ? 2 : 0))
          end
          expect(streams.map { |stream| stream["target"] }).not_to include(
            "like_action_jjaek_#{jjaek.id}", "book_friend_like_action_jjaek_#{jjaek.id}"
          )

          page.at_css("##{panel_id}").replace(panel_stream.at_css("template").inner_html)
          list = page.at_css("##{panel_id}_list")
          if operation == "destroy"
            expect(list.text).not_to include("My comment")
            expect(list.css("article")).to be_empty
          else
            expect(list.text).to include("Synced comment")
          end
          expect(page.at_css("##{other_panel_id}_list").inner_html).to eq(other_list)
          expect(page.at_css("##{other_panel_id} > div:last-child textarea")).to eq(other_draft)
          expect(other_draft.text).to eq("Unsubmitted draft")
          expect(page.at_css("##{panel_id} > div:last-child textarea").text).to be_blank
          own_ids = page.css("##{panel_id} [id]").map { |node| node["id"] }
          other_ids = page.css("##{other_panel_id} [id]").map { |node| node["id"] }
          expect(own_ids & other_ids).to be_empty

          get jjaek_comments_path(jjaek, comments_context: other_context, book_id: book.id, panel_state: "closed"), headers: stream_headers
          closed_panel = Nokogiri::HTML.fragment(Nokogiri::HTML.fragment(response.body).at_css("template").inner_html)
          expect(closed_panel.at_css("##{other_panel_id}")).to be_present
          expect(closed_panel.at_css("##{other_panel_id}_list")).to be_nil

          get jjaek_comments_path(jjaek, comments_context: other_context, book_id: book.id), headers: stream_headers
          reopened_list = Nokogiri::HTML.fragment(response.body).at_css("template ##{other_panel_id}_list")
          if operation == "destroy"
            expect(reopened_list.css("article")).to be_empty
          else
            expect(reopened_list.text).to include("Synced comment")
          end
        end
      end

      %w[create update].each do |operation|
        it "keeps validation errors in the requested panel after failed #{operation}" do
          invalid_content = "x" * 201
          expect {
            if operation == "create"
              post jjaek_comments_path(jjaek), params: context_params.merge(comment: { content: invalid_content }), headers: stream_headers
            else
              patch jjaek_comment_path(jjaek, comment), params: context_params.merge(comment: { content: invalid_content, edit_version: comment.edit_version }), headers: stream_headers
            end
          }.not_to change(jjaek.comments, :count)

          expect(response).to have_http_status(:unprocessable_content)
          expect(comment.reload.content).to eq("My comment")
          streams = Nokogiri::HTML.fragment(response.body).css("turbo-stream")
          expect(streams.map { |stream| stream["target"] }).to eq([ panel_id ])
          expect(streams.css("textarea").map { |field| field.text.strip }).to include(invalid_content)
          expect(response.body).to include(I18n.t("content_form.too_long", count: 200))
        end
      end
    end
  end

  %w[detail home profile].each do |requested_context|
    context "when updating from the #{requested_context} comments panel" do
      let(:panel_id) do
        case requested_context
        when "profile" then "comments_panel_profile_#{author.id}_jjaek_#{jjaek.id}"
        when "home" then "comments_panel_home_jjaek_#{jjaek.id}"
        else "comments_panel_jjaek_#{jjaek.id}"
        end
      end
      let(:context_params) { { comments_context: requested_context, profile_user_id: author.id } }
      let(:stream_headers) { { "Accept" => "text/vnd.turbo-stream.html" } }

      before { sign_in user }

      it "replaces the selected panel and flash without changing count or like targets" do
        patch jjaek_comment_path(jjaek, comment),
              params: context_params.merge(comment: { content: "Updated in #{requested_context}", edit_version: comment.edit_version }), headers: stream_headers

        expect(response).to have_http_status(:ok)
        expect(comment.reload.content).to eq("Updated in #{requested_context}")
        streams = Nokogiri::HTML.fragment(response.body).css("turbo-stream")
        expect(streams.map { |stream| [ stream["action"], stream["target"] ] }).to eq([
          [ "replace", panel_id ], [ "update", "flash-messages" ]
        ])
        expect(response.body).to include(I18n.t("comments.notices.updated"))
        expect(streams.at_css("template input[name='comments_context']")["value"]).to eq(requested_context)
        if requested_context == "profile"
          expect(streams.at_css("template input[name='profile_user_id']")["value"]).to eq(author.id.to_s)
        end
      end

      it "keeps submitted invalid content and errors in the selected panel alone" do
        invalid_content = "x" * 201
        patch jjaek_comment_path(jjaek, comment),
              params: context_params.merge(comment: { content: invalid_content, edit_version: comment.edit_version }), headers: stream_headers

        expect(response).to have_http_status(:unprocessable_content)
        expect(comment.reload.content).to eq("My comment")
        streams = Nokogiri::HTML.fragment(response.body).css("turbo-stream")
        expect(streams.map { |stream| [ stream["action"], stream["target"] ] }).to eq([ [ "replace", panel_id ] ])
        expect(streams.css("textarea").map { |field| field.text.strip }).to include(invalid_content)
        expect(streams.at_css("input[name='comment[edit_version]']")["value"]).to eq(comment.edit_version.to_s)
        expect(response.body).to include(I18n.t("content_form.too_long", count: 200))
      end
    end
  end

  it "falls back to the detail comments panel target for invalid comments context" do
    sign_in user

    post jjaek_comments_path(jjaek),
         params: { comment: { content: "Invalid context note" }, comments_context: "profile" },
         headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
  end

  it "falls back to the detail comments panel target for missing profile context owner" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "profile"),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("comments_panel_profile_")
  end

  it "falls back to the detail comments panel target when the book context does not match the jjaek" do
    other_book = Book.create!(title: "다른 책", authors_text: "저자")
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "book", book_id: other_book.id),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("comments_panel_book_#{other_book.id}_jjaek_#{jjaek.id}")
  end

  it "falls back to detail when group context is used for a personal Jjaek" do
    sign_in user

    get jjaek_comments_path(jjaek, comments_context: "group"),
        headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_group_jjaek_#{jjaek.id}"))
  end

  it "creates a notification when another user comments on your jjaek" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek), params: { comment: { content: "Nice note" } }
    }.to change(Notification, :count).by(1)

    notification = Notification.last
    expect(notification).to be_comment_created
    expect(notification.recipient).to eq(author)
    expect(notification.actor).to eq(user)
    expect(notification.notifiable).to eq(Comment.last)
  end

  it "does not create a notification when commenting on your own jjaek" do
    sign_in author

    expect {
      post jjaek_comments_path(jjaek), params: { comment: { content: "Own note" } }
    }.not_to change(Notification, :count)
  end

  it "re-renders the jjaek page when comment creation fails" do
    jjaek.likes.create!(user:)
    jjaek.likes.create!(user: author)
    sign_in user

    post jjaek_comments_path(jjaek), params: { comment: { content: "" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("댓글")
    expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 1))
    expect(response.body).not_to include(I18n.t("jjaeks.meta.comments", count: 2))
    expect(response.body).to include(I18n.t("jjaeks.meta.likes", count: 2), I18n.t("likes.actions.unlike"))
  end

  it "preserves the edited comment and detail summaries when an HTML update fails" do
    BookFriendship.create!(requester: user, addressee: author, status: :accepted)
    author.bookshelf_entries.create!(book: book).user_book.update!(status: :reading)
    jjaek.likes.create!(user: user)
    user.jjaeks.create!(quoted_jjaek: jjaek, content: "Visible requote")
    sign_in user
    invalid_content = "x" * 201

    expect {
      patch jjaek_comment_path(jjaek, comment),
            params: { comment: { content: invalid_content, edit_version: comment.edit_version } }, headers: { "Accept" => "text/html" }
    }.not_to change(jjaek.comments, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.media_type).to eq("text/html")
    expect(comment.reload.content).to eq("My comment")
    page = Nokogiri::HTML(response.body)
    expect(page.css("#comment_#{comment.id} textarea").map { |field| field.text.strip }).to include(invalid_content)
    expect(response.body).to include(I18n.t("content_form.too_long", count: 200))
    expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 1),
                                     I18n.t("jjaeks.meta.likes", count: 1),
                                     I18n.t("jjaeks.meta.requotes", count: 1),
                                     I18n.t("likes.actions.unlike"))
    expect(page.css("[data-current-reading-state]").text).to include(I18n.t("bookshelf_entries.statuses.reading"))
  end

  it "replaces only the comments panel on turbo stream comment creation failure" do
    jjaek.update!(content: "JJAKE_CARD_FAILURE_ONLY_BODY")
    sign_in user
    expect(Notification).not_to receive(:find_or_create_by!)

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "" } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change(jjaek.comments, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comment_action_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="flash-messages"))
    expect(response.body).to include(%(name="comment[content]"))
    expect(response.body).to include("field_with_errors")
    expect(response.body).not_to include("JJAKE_CARD_FAILURE_ONLY_BODY")
  end

  it "replaces only the home comments panel on turbo stream comment creation failure with home context" do
    sign_in user

    expect {
      post jjaek_comments_path(jjaek),
           params: { comment: { content: "" }, comments_context: "home" },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change(jjaek.comments, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comment_action_jjaek_#{jjaek.id}"))
    expect(response.body).to include("field_with_errors")
  end

  it "shows the comment author's avatar on the jjaek page" do
    sign_in user

    get jjaek_path(jjaek)

    expect(response.body).to include("user_profile_")
    expect(response.body).to include("_128")
    expect(response.body).to include(%(alt="#{user.name}"))
    expect(response.body).to include(I18n.t("comments.actions.edit"))
    panel = Nokogiri::HTML(response.body).at_css("#comments_panel_jjaek_#{jjaek.id}")
    expect(panel).to be_present
    close_links = panel.css("a").select { |link| link.text.strip == I18n.t("comments.actions.close_inline") }
    expect(close_links).to be_empty
  end

  it "redirects guests to sign in when creating a comment" do
    post jjaek_comments_path(jjaek), params: { comment: { content: "Guest comment" } }

    expect(response).to redirect_to(new_user_session_path)
  end

  it "lets the author update their own comment" do
    sign_in user

    patch jjaek_comment_path(jjaek, comment), params: { comment: { content: "Updated comment", edit_version: comment.edit_version } }

    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(comment.reload.content).to eq("Updated comment")
  end

  it "updates only the requested personal comments panel through Turbo" do
    sign_in user

    patch jjaek_comment_path(jjaek, comment),
          params: { comment: { content: "Home updated", edit_version: comment.edit_version }, comments_context: "home" },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response).to have_http_status(:ok)
    expect(comment.reload.content).to eq("Home updated")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"), "Home updated")
    expect(response.body).not_to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  it "rejects missing, malformed and future versions in the HTML fallback" do
    sign_in user
    path = jjaek_comment_path(jjaek, comment)
    version = comment.edit_version.to_s

    [ nil, {}, { edit_version: "0#{version}" }, { edit_version: [ version ] }, { edit_version: comment.edit_version + 1 } ].each do |submitted|
      draft = submitted&.merge(content: "Rejected draft")
      patch path, params: { comment: draft }

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(jjaek_path(jjaek, anchor: "comment_#{comment.id}"))
      expect(flash[:alert]).to eq(I18n.t("content_edit.conflict"))
      expect(comment.reload).to have_attributes(content: "My comment", edit_version: version.to_i)
    end
  end

  it "rejects a stale Turbo update and redirects to the latest comment on the Jjaek detail page" do
    sign_in user
    headers = { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" }
    version = comment.edit_version
    comment.update!(content: "Latest comment")

    expect do
      patch jjaek_comment_path(jjaek, comment),
            params: { comments_context: "home", comment: { content: "Discarded draft", edit_version: version } }, headers:
    end.not_to change(Notification, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(jjaek, anchor: "comment_#{comment.id}"))
    expect(comment.reload).to have_attributes(content: "Latest comment", edit_version: version + 1)

    follow_redirect!(headers:)
    expect(response.media_type).to eq("text/html")
    document = Nokogiri::HTML(response.body)
    expect(document.at_css("#flash-messages [role='alert']").text).to include(I18n.t("content_edit.conflict"))
    card = document.at_css("#comment_#{comment.id}")
    expect(card.at_css("[data-comment-edit-target='display']").text).to eq("Latest comment")
    expect(card.at_css("[data-comment-edit-target='form']")["class"].split).to include("hidden")
    expect(card.at_css("input[name='comment[edit_version]']")["value"]).to eq(comment.edit_version.to_s)
    expect(card.text).not_to include("Discarded draft")
  end

  it "does not allow another user to update the comment" do
    sign_in author

    patch jjaek_comment_path(jjaek, comment), params: { comment: { content: "Hijacked" } }

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).not_to eq(I18n.t("comments.alerts.stale_action"))
    expect(comment.reload.content).to eq("My comment")
  end

  it "redirects a stale update for a deleted personal comment without side effects" do
    comment_id = comment.id
    comment.destroy!
    sign_in user
    notification_count = Notification.count

    expect {
      patch jjaek_comment_path(jjaek, comment_id), params: { comment: { content: "Too late" } }
    }.not_to change(Comment, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.alerts.stale_action"))
    expect(Notification.count).to eq(notification_count)
  end

  it "treats a comment ID from another jjaek as a stale update" do
    other_jjaek = user.jjaeks.create!(content: "Other personal jjaek")
    sign_in user

    expect {
      patch jjaek_comment_path(other_jjaek, comment), params: { comment: { content: "Wrong parent" } }
    }.not_to change(Comment, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(other_jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.alerts.stale_action"))
    expect(comment.reload.content).to eq("My comment")
  end

  it "does not update an existing comment on a hidden jjaek" do
    own_jjaek = user.jjaeks.create!(content: "Hidden source")
    own_comment = own_jjaek.comments.create!(user:, content: "Before moderation")
    own_jjaek.update!(hidden_at: Time.current)
    sign_in user

    patch jjaek_comment_path(own_jjaek, own_comment), params: { comment: { content: "After moderation" } }

    expect(response).to redirect_to(root_path)
    expect(own_comment.reload.content).to eq("Before moderation")
  end

  it "keeps inaccessible group jjaeks hidden before looking up a stale update" do
    %i[approval_group private_group].each do |group_type|
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "#{group_type} update", group_type:)
      group_jjaek = author.jjaeks.create!(group:, content: "Inaccessible source")
      deleted_comment = group_jjaek.comments.create!(user: author, content: "Deleted comment")
      comment_id = deleted_comment.id
      deleted_comment.destroy!
      sign_in user

      patch jjaek_comment_path(group_jjaek, comment_id), params: { comment: { content: "Blocked" } }

      expect(response).to have_http_status(:not_found)
      expect(flash[:alert]).not_to eq(I18n.t("comments.alerts.stale_action"))
    end
  end

  it "deletes the current user's comment" do
    sign_in user

    expect {
      delete jjaek_comment_path(jjaek, comment)
    }.to change(Comment, :count).by(-1)
  end

  it "redirects a stale destroy for a deleted personal comment without side effects" do
    comment_id = comment.id
    comment.destroy!
    sign_in user
    notification_count = Notification.count

    expect {
      delete jjaek_comment_path(jjaek, comment_id)
    }.not_to change(Comment, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.alerts.stale_action"))
    expect(Notification.count).to eq(notification_count)
  end

  it "treats a comment ID from another jjaek as a stale destroy" do
    other_jjaek = user.jjaeks.create!(content: "Other personal jjaek")
    sign_in user

    expect {
      delete jjaek_comment_path(other_jjaek, comment)
    }.not_to change(Comment, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(jjaek_path(other_jjaek))
    expect(flash[:alert]).to eq(I18n.t("comments.alerts.stale_action"))
    expect(comment.reload.content).to eq("My comment")
  end

  it "keeps Pundit handling for another user's live comment destroy" do
    sign_in author

    expect {
      delete jjaek_comment_path(jjaek, comment)
    }.not_to change(Comment, :count)

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).not_to eq(I18n.t("comments.alerts.stale_action"))
    expect(comment.reload.content).to eq("My comment")
  end

  it "keeps the html fallback redirect when deleting a comment" do
    sign_in user

    delete jjaek_comment_path(jjaek, comment)

    expect(response).to redirect_to(jjaek_path(jjaek))
    expect(flash[:notice]).to eq(I18n.t("comments.notices.destroyed"))
  end

  it "replaces only the comments panel on turbo stream comment deletion" do
    jjaek.update!(content: "JJAKE_CARD_DELETE_ONLY_BODY")
    comment.update!(content: "COMMENT_TO_DELETE_BODY")
    remaining_comment = jjaek.comments.create!(user: author, content: "COMMENT_TO_KEEP_BODY")
    sign_in user

    expect {
      delete jjaek_comment_path(jjaek, comment), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Comment, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("comments.notices.destroyed"))
    expect(response.body).not_to include("COMMENT_TO_DELETE_BODY")
    expect(response.body).to include(remaining_comment.content)
    expect(response.body).to include(I18n.t("jjaeks.meta.comments", count: 1))
    expect(response.body).not_to include("JJAKE_CARD_DELETE_ONLY_BODY")
  end

  it "replaces the home comments panel on turbo stream comment deletion with home context" do
    comment.update!(content: "HOME_COMMENT_TO_DELETE_BODY")
    sign_in user

    expect {
      delete jjaek_comment_path(jjaek, comment),
             params: { comments_context: "home" },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(Comment, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(target="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include(%(target="comments_panel_jjaek_#{jjaek.id}"))
    expect(response.body).to include(%(id="comments_panel_home_jjaek_#{jjaek.id}"))
    expect(response.body).not_to include("HOME_COMMENT_TO_DELETE_BODY")
    expect(response.body).to include(%(target="comment_action_jjaek_#{jjaek.id}"))
  end

  describe "group Jjaek comments" do
    it "lets an active member create a comment and renders the group Turbo panel" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Group comments", group_type: :private_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Group source")
      sign_in user

      expect {
        post jjaek_comments_path(group_jjaek),
             params: { comment: { content: "Group note" }, comments_context: "group" },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change(group_jjaek.comments, :count).by(1)

      expect(response.body).to include(%(target="comments_panel_group_jjaek_#{group_jjaek.id}"))
      expect(response.body).to include(%(target="comment_action_jjaek_#{group_jjaek.id}"))
      expect(response.body).to include("Group note")
    end

    it "does not create a comment after the group is closed" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Closed comments", group_type: :public_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Existing source")
      group.update!(
        lifecycle_status: :inactive,
        closure_reason: "Test closure",
        closed_at: Time.current
      )
      sign_in user

      expect {
        post jjaek_comments_path(group_jjaek), params: { comment: { content: "Blocked" } }
      }.not_to change(Comment, :count)
    end

    it "keeps group comments readable but blocks creation while activity-suspended" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Suspended comments", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active, moderation_status: :activity_suspended)
      group_jjaek = author.jjaeks.create!(group:, content: "Readable source")
      existing = group_jjaek.comments.create!(user: author, content: "Readable comment")
      sign_in user

      get jjaek_comments_path(group_jjaek, comments_context: "group"),
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(existing.content)
      expect(response.body).not_to include(%(name="comment[content]"))

      expect {
        post jjaek_comments_path(group_jjaek), params: { comment: { content: "Blocked" } }
      }.not_to change(Comment, :count)
    end

    it "blocks update but allows deletion of an activity-suspended member's comment" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Suspended edits", group_type: :private_group)
      group.group_memberships.create!(user:, status: :active, moderation_status: :activity_suspended)
      group_jjaek = author.jjaeks.create!(group:, content: "Group source")
      own_comment = group_jjaek.comments.create!(user:, content: "Before")
      sign_in user

      patch jjaek_comment_path(group_jjaek, own_comment), params: { comment: { content: "Blocked update" } }
      expect(own_comment.reload.content).to eq("Before")

      expect { delete jjaek_comment_path(group_jjaek, own_comment) }.to change(Comment, :count).by(-1)
    end

    it "lets a public nonmember read comments without showing or accepting the form" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Public comments", group_type: :public_group)
      group_jjaek = author.jjaeks.create!(group:, content: "Public source")
      sign_in user

      get group_path(group)
      count = Nokogiri::HTML(response.body).at_css("#comment_action_jjaek_#{group_jjaek.id}")
      expect(count.text.strip).to eq(I18n.t("jjaeks.meta.comments", count: 0))
      expect(count.at_css("a")).to be_nil

      existing = group_jjaek.comments.create!(user: author, content: "Readable comment")
      get group_path(group)
      link = Nokogiri::HTML(response.body).at_css("#comment_action_jjaek_#{group_jjaek.id} a")
      expect(link["href"]).to eq(jjaek_comments_path(group_jjaek, comments_context: "group"))
      expect(link["data-turbo-stream"]).to eq("true")

      get jjaek_comments_path(group_jjaek, comments_context: "group"),
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(existing.content)
      expect(response.body).not_to include(%(name="comment[content]"))

      expect {
        post jjaek_comments_path(group_jjaek), params: { comment: { content: "Blocked" } }
      }.not_to change(Comment, :count)
    end

    it "hides approval and private comment indexes from nonmembers" do
      %i[approval_group private_group].each do |group_type|
        group = Group.create!(lifecycle_status: :active, group_admin: author, name: group_type.to_s, group_type:)
        group_jjaek = author.jjaeks.create!(group:, content: "Hidden source")
        sign_in user

        get jjaek_comments_path(group_jjaek), headers: { "Accept" => "text/vnd.turbo-stream.html" }
        expect(response).to have_http_status(:not_found)
      end
    end

    it "hides approval and private comment creation from nonmembers" do
      %i[approval_group private_group].each do |group_type|
        group = Group.create!(lifecycle_status: :active, group_admin: author, name: "#{group_type} create", group_type:)
        group_jjaek = author.jjaeks.create!(group:, content: "Hidden source")
        sign_in user

        post jjaek_comments_path(group_jjaek), params: { comment: { content: "Blocked" } }
        expect(response).to have_http_status(:not_found)
      end
    end

    it "returns the group panel with 422 on validation failure" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Invalid comment", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Group source")
      sign_in user

      post jjaek_comments_path(group_jjaek),
           params: { comment: { content: "" }, comments_context: "group" },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(%(target="comments_panel_group_jjaek_#{group_jjaek.id}"))
      expect(response.body).not_to include(%(target="comment_action_jjaek_#{group_jjaek.id}"))
    end

    it "updates only the group panel and count when an active member deletes a comment" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Delete comment", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Group source")
      own_comment = group_jjaek.comments.create!(user:, content: "Delete me")
      sign_in user

      expect {
        delete jjaek_comment_path(group_jjaek, own_comment),
               params: { comments_context: "group" },
               headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change(Comment, :count).by(-1)

      expect(response.body).to include(%(target="comments_panel_group_jjaek_#{group_jjaek.id}"))
      expect(response.body).to include(%(target="comment_action_jjaek_#{group_jjaek.id}"))
      expect(response.body).not_to include("Delete me")
    end

    it "lets a former member delete only their own old comment safely" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Old comments", group_type: :private_group)
      membership = group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Private source")
      own_comment = group_jjaek.comments.create!(user:, content: "Old comment")
      other_comment = group_jjaek.comments.create!(user: author, content: "Other comment")
      membership.destroy!
      sign_in user

      expect {
        delete jjaek_comment_path(group_jjaek, own_comment),
               headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change(Comment, :count).by(-1)
      expect(response).to redirect_to(groups_path)
      expect(response.body).not_to include(group_jjaek.content, other_comment.content)

      expect {
        delete jjaek_comment_path(group_jjaek, other_comment)
      }.not_to change(Comment, :count)

      former_comment = group_jjaek.comments.create!(user:, content: "Former comment")
      expect {
        delete jjaek_comment_path(group_jjaek, former_comment)
      }.to change(Comment, :count).by(-1)
      expect(response).to redirect_to(groups_path)
    end

    it "redirects a former member's stale old comment destroy to groups" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Deleted old comment", group_type: :private_group)
      membership = group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Private source")
      own_comment = group_jjaek.comments.create!(user:, content: "Old comment")
      comment_id = own_comment.id
      membership.destroy!
      own_comment.destroy!
      sign_in user

      expect {
        delete jjaek_comment_path(group_jjaek, comment_id)
      }.not_to change(Comment, :count)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(groups_path)
      expect(flash[:alert]).to eq(I18n.t("comments.alerts.stale_action"))
    end

    it "shows a public nonmember the empty comment count and personal requote without member actions" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Group card", group_type: :public_group)
      group_jjaek = author.jjaeks.create!(group:, content: "CARD_ACTIONS")
      sign_in user

      get group_path(group)

      card = Nokogiri::HTML(response.body).at_css("article#jjaek_#{group_jjaek.id}")
      count = card.at_css("#comment_action_jjaek_#{group_jjaek.id}")
      expect(count.text.strip).to eq(I18n.t("jjaeks.meta.comments", count: 0))
      expect(count.at_css("a")).to be_nil
      expect(card.at_css("form[action='#{jjaek_like_path(group_jjaek)}']")).to be_nil
      expect(card.at_css("a[href='#{new_jjaek_path(quoted_jjaek_id: group_jjaek.id, return_to: group_path(group))}']")).to be_present
      expect(card.at_css("a[href^='#{new_group_jjaek_path(group)}']")).to be_nil
    end


    it "shows the form and only the current user's delete action to an active member" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Comment controls", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Controls")
      own_comment = group_jjaek.comments.create!(user:, content: "Mine")
      other_comment = group_jjaek.comments.create!(user: author, content: "Theirs")
      sign_in user

      get jjaek_path(group_jjaek)

      document = Nokogiri::HTML(response.body)
      own_comment_ui = document.at_css("#comment_#{own_comment.id}")
      other_comment_ui = document.at_css("#comment_#{other_comment.id}")

      expect(own_comment_ui.at_css('[data-comment-edit-target="actions"]').text).to match(/수정.*삭제/m)
      expect(own_comment_ui.at_css('[data-action="comment-edit#open"]')["class"]).to include("whitespace-nowrap", "shrink-0")
      delete_form = own_comment_ui.at_css(%(form[action="#{jjaek_comment_path(group_jjaek, own_comment)}"]))
      expect(delete_form["class"]).to include("shrink-0")
      expect(delete_form.at_css("button")["class"]).to include("whitespace-nowrap")
      expect(own_comment_ui.at_css('[data-comment-edit-target="display"]')["class"]).not_to include("hidden")
      expect(own_comment_ui.at_css('[data-comment-edit-target="form"]')["class"]).to include("hidden")
      expect(
        own_comment_ui
          .at_css('textarea[name="comment[content]"]')
          .text
          .delete_prefix("\n")
      ).to eq(own_comment.content)
      expect(other_comment_ui.at_css('[data-action="comment-edit#open"]')).to be_nil
    end


    it "hides edit but keeps delete for a former member's public group comment" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Former controls", group_type: :public_group)
      membership = group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "Controls")
      own_comment = group_jjaek.comments.create!(user:, content: "Mine")
      membership.destroy!
      sign_in user

      get jjaek_path(group_jjaek)

      comment_card = Nokogiri::HTML(response.body).at_css("#comment_#{own_comment.id}")
      expect(comment_card).to be_present
      expect(comment_card.css("button[data-action='comment-edit#open'], [data-comment-edit-target='form']")).to be_empty
      delete_form = comment_card.at_css("form[action='#{jjaek_comment_path(group_jjaek, own_comment)}']")
      expect(delete_form).to be_present
      expect(delete_form.at_css("input[name='_method']")["value"]).to eq("delete")
      expect(delete_form.at_css("button").text.strip).to eq(I18n.t("comments.actions.delete"))
    end

    it "updates only the group comments panel through Turbo" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Turbo update", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "GROUP_CARD_BODY")
      own_comment = group_jjaek.comments.create!(user:, content: "Before update")
      sign_in user

      patch jjaek_comment_path(group_jjaek, own_comment),
            params: { comment: { content: "After update", edit_version: own_comment.edit_version }, comments_context: "group" },
            headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:ok)
      expect(own_comment.reload.content).to eq("After update")
      expect(response.body).to include(%(target="comments_panel_group_jjaek_#{group_jjaek.id}"), "After update")
      expect(response.body).not_to include(%(target="comment_action_jjaek_#{group_jjaek.id}"), "GROUP_CARD_BODY")
    end

    it "returns the group panel with 422 when a Turbo update is invalid" do
      group = Group.create!(lifecycle_status: :active, group_admin: author, name: "Invalid update", group_type: :approval_group)
      group.group_memberships.create!(user:, status: :active)
      group_jjaek = author.jjaeks.create!(group:, content: "GROUP_UPDATE_FAILURE_BODY")
      own_comment = group_jjaek.comments.create!(user:, content: "Before update")
      sign_in user

      patch jjaek_comment_path(group_jjaek, own_comment),
            params: { comment: { content: "", edit_version: own_comment.edit_version }, comments_context: "group" },
            headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(own_comment.reload.content).to eq("Before update")
      expect(response.body).to include(%(target="comments_panel_group_jjaek_#{group_jjaek.id}"), "field_with_errors")
      expect(response.body).not_to include(%(target="comment_action_jjaek_#{group_jjaek.id}"), "GROUP_UPDATE_FAILURE_BODY")

      document = Nokogiri::HTML(response.body)
      comment_ui = document.at_css("#comment_#{own_comment.id}")
      expect(comment_ui.at_css('[data-comment-edit-target="display"]')["class"]).to include("hidden")
      expect(comment_ui.at_css('[data-comment-edit-target="form"]')["class"]).not_to include("hidden")
      expect(comment_ui.at_css(".field_with_errors")).to be_present
    end
  end
end
