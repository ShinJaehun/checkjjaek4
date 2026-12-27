require "rails_helper"

RSpec.describe "System administrator activity isolation", type: :request do
  let(:admin) { User.create!(name: "Operations", email: "activity-isolation-admin@example.com", password: "password123!", global_admin: true) }
  let(:reader) { User.create!(name: "Reader", email: "activity-isolation-reader@example.com", password: "password123!") }

  it "keeps ordinary feeds, search and activity history out of the administrator session" do
    sign_in admin

    get root_path
    expect(response).to redirect_to(admin_root_path)
    get root_path, params: { cursor: "unused" }, headers: {
      "Accept" => "text/vnd.turbo-stream.html", "X-Feed-Pagination" => "true"
    }
    expect(response).to redirect_to(admin_root_path)

    [ discovery_path, search_path(q: reader.name), book_search_path,
      lookup_books_path, jjaek_books_path, account_relationships_path ].each do |path|
      get path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    end

    get account_content_history_path
    expect(response).to have_http_status(:not_found)
    get account_settings_path
    expect(response).to have_http_status(:ok)
  end

  it "retains investigation links and removes writing controls even with a legacy reaction" do
    group = Group.create!(name: "Private club", group_admin: reader, group_type: :private_group, lifecycle_status: :active)
    book = Book.create!(title: "Attached investigation book")
    post_record = create_jjaek_with_books(user: reader, group:, books: [ book ], content: "Private investigation post")
    comment = post_record.comments.create!(user: reader, content: "Investigation comment")
    post_record.likes.create!(user: admin)
    sign_in admin

    get content_admin_group_path(group)
    expect(response).to have_http_status(:ok)
    inventory = Nokogiri::HTML(response.body)
    direct = inventory.at_css("#group_timeline_jjaek_#{post_record.id} a[href^='#{jjaek_path(post_record)}?']")
    expect(direct).to be_present
    get direct["href"]

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(post_record.content, comment.content, book.title)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("body > header nav[aria-label='운영 관리'] a[href='#{admin_groups_path}']")).to be_present
    expect(page.at_css("a[href^='#{new_admin_jjaek_hide_path(post_record)}']")).to be_present
    expect(page.at_css("form[action='#{jjaek_comments_path(post_record)}']")).to be_nil
    expect(page.at_css("form[action='#{jjaek_like_path(post_record)}']")).to be_nil

    get jjaek_comments_path(post_record), params: { comments_context: "detail" },
      headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content)

    get book_path(book, group_id: group.id, return_to: jjaek_path(post_record))
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(book.title)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("body > header nav[aria-label='운영 관리'] a[href='#{admin_users_path}']")).to be_present
    expect(page.at_css("body > header [aria-controls='global-book-search-dialog']")).to be_nil
    expect(page.at_css("main form[action='#{bookshelf_entries_path}']")).to be_nil
    expect(page.at_css("main form[action='#{group_jjaeks_path(group)}']")).to be_nil
  end

  it "rejects direct writing and reaction requests without changing legacy activity" do
    original = reader.jjaeks.create!(content: "Readable original", visibility: :public_jjaek)
    own_post = admin.jjaeks.create!(content: "Legacy administrator post")
    own_comment = original.comments.create!(user: admin, content: "Legacy administrator comment")
    own_like = own_post.likes.create!(user: admin)
    group = Group.create!(name: "Readers", group_admin: reader, lifecycle_status: :active)
    context = { context: "admin", return_to: content_admin_user_path(reader) }
    sign_in admin

    expect {
      post jjaeks_path, params: context.merge(jjaek: { content: "New post" })
      expect(response).to redirect_to(root_path)
      post jjaeks_path, params: context.merge(jjaek: { quoted_jjaek_id: original.id, content: "New requote" })
      expect(response).to redirect_to(root_path)
      post group_jjaeks_path(group), params: context.merge(jjaek: { quoted_jjaek_id: original.id, content: "New group share" })
      expect(response).to redirect_to(root_path)
      patch jjaek_path(own_post), params: context.merge(jjaek: { edit_version: own_post.edit_version, content: "Changed" })
      expect(response).to redirect_to(root_path)
      delete jjaek_path(own_post), params: context
      expect(response).to redirect_to(root_path)
    }.not_to change(Jjaek, :count)
    expect(own_post.reload).to have_attributes(content: "Legacy administrator post", deleted_at: nil)

    expect {
      post jjaek_comments_path(original), params: { comment: { content: "New comment" } }
      expect(response).to redirect_to(root_path)
      patch jjaek_comment_path(original, own_comment), params: {
        comment: { edit_version: own_comment.edit_version, content: "Changed" }
      }
      expect(response).to redirect_to(root_path)
      delete jjaek_comment_path(original, own_comment)
      expect(response).to redirect_to(root_path)
    }.not_to change(Comment, :count)
    expect(own_comment.reload.content).to eq("Legacy administrator comment")

    expect {
      post jjaek_like_path(original), headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response).to redirect_to(root_path)
      delete jjaek_like_path(own_post)
      expect(response).to redirect_to(root_path)
    }.not_to change(Like, :count)
    expect(own_like.reload).to be_persisted
  end

  it "blocks relationship creation in either direction and rejects actions based on legacy relationships" do
    other = User.create!(name: "Other reader", email: "activity-isolation-other@example.com", password: "password123!")
    [ [ reader, admin ], [ admin, reader ] ].each do |actor, target|
      sign_in actor
      expect { post user_follow_path(target) }.not_to change(Follow, :count)
      expect(response).to redirect_to(root_path)
      expect { post user_book_friendship_path(target) }.not_to change(BookFriendship, :count)
      expect(response).to redirect_to(root_path)
    end

    legacy_follow = admin.active_follows.create!(followee: reader)
    legacy_friendship = BookFriendship.create!(requester: admin, addressee: reader, status: :accepted)
    pending = BookFriendship.create!(requester: admin, addressee: other, status: :pending)
    sign_in admin
    delete user_follow_path(reader)
    expect(response).to redirect_to(root_path)
    expect(legacy_follow.reload).to be_persisted
    delete user_book_friendship_path(reader), params: { friendship_id: legacy_friendship.id, friendship_status: "accepted" }
    expect(response).to redirect_to(root_path)
    expect(legacy_friendship.reload).to be_accepted

    sign_in other
    patch user_book_friendship_path(admin), params: { friendship_id: pending.id, friendship_status: "pending" }
    expect(response).to redirect_to(root_path)
    expect(pending.reload).to be_pending

    [ [ reader, admin ], [ admin, reader ] ].each do |actor, target|
      sign_in actor
      expect {
        post jjaeks_path, params: { jjaek: { target_user_id: target.id, content: "New profile conversation" } }
      }.not_to change(Jjaek, :count)
      expect(response).to redirect_to(root_path)
    end
  end

  it "denies direct library, placement and note commands for legacy reading records" do
    entry = admin.bookshelf_entries.create!(book: Book.create!(title: "Legacy book"))
    new_book = Book.create!(title: "New book")
    target = admin.bookshelves.create!(name: "Legacy target")
    note = entry.user_book.book_notes.create!(title: "Legacy note", body: "Private observation")
    sticker = StickerDefinition.find_or_create_by!(key: "loved_it") { |definition| definition.name = "Loved it" }
    original_shelf = entry.bookshelf
    sign_in admin

    get user_library_path(admin)
    expect(response).to redirect_to(user_path(admin))
    expect { post bookshelves_path, params: { bookshelf: { name: "New shelf" } } }.not_to change(Bookshelf, :count)
    expect(response).to redirect_to(root_path)
    expect {
      post bookshelf_entries_path, params: { book_id: new_book.id, bookshelf_entry: { bookshelf_id: target.id } }
      expect(response).to redirect_to(root_path)
      patch move_bookshelf_entry_path(entry), params: { bookshelf_id: target.id, expected_bookshelf_id: original_shelf.id }
      expect(response).to redirect_to(root_path)
      patch bookshelf_entry_path(entry), params: {
        bookshelf_entry: { status: "finished", sticker_definition_ids: [ sticker.id ] }
      }
      expect(response).to redirect_to(root_path)
      delete bookshelf_entry_path(entry)
      expect(response).to redirect_to(root_path)
    }.not_to change(BookshelfEntry, :count)
    expect(admin.user_books.exists?(book: new_book)).to be(false)
    expect(entry.reload.bookshelf).to eq(original_shelf)
    expect(entry.user_book.status).not_to eq("finished")
    expect(entry.user_book.sticker_definition_ids).to be_empty

    note_path = book_book_note_path(entry.book, note)
    get note_path
    expect(response).to redirect_to(root_path)
    expect(response.body).not_to include(note.title)
    patch note_path, params: { book_note: { edit_version: note.edit_version, title: "Changed note" } }
    expect(response).to redirect_to(root_path)
    expect(note.reload.title).to eq("Legacy note")
  end
end
