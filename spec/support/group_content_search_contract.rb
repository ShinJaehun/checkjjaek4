# Admin and Group queries run this contract with their own search boundaries.
RSpec.shared_examples "group content search contract" do |search_context|
  let(:group_admin) { User.create!(name: "Group owner", email: "search-contract-owner@example.com", password: "password123!") }
  let(:platform_admin) { User.create!(name: "Platform operator", email: "search-contract-platform@example.com", password: "password123!", global_admin: true) }
  let(:named_author) { User.create!(name: "RootNameNeedle", email: "root-email-needle@example.com", password: "password123!") }
  let(:comment_author) { User.create!(name: "CommentNameNeedle", email: "comment-email-needle@example.com", password: "password123!") }
  let(:other_author) { User.create!(name: "Other writer", email: "search-contract-other@example.com", password: "password123!") }
  let(:group) { Group.create!(lifecycle_status: :active, group_admin:, name: "Search contract group", group_type: :private_group) }

  before do
    @visible_root = named_author.jjaeks.create!(group:, content: "VisibleRootNeedle")
    @visible_comment = @visible_root.comments.create!(user: comment_author, content: "VisibleCommentNeedle")

    @group_hidden_root = other_author.jjaeks.create!(group:, content: "GroupHiddenRootNeedle")
    Jjaeks::Hide.new(@group_hidden_root, actor: group_admin, public_reason: "other").call!
    @group_hidden_comment = @visible_root.comments.create!(user: other_author, content: "GroupHiddenCommentNeedle")
    Comments::Hide.new(@group_hidden_comment, actor: group_admin, public_reason: "other").call!

    @platform_hidden_root = other_author.jjaeks.create!(group:, content: "PlatformHiddenRootNeedle")
    Jjaeks::Hide.new(@platform_hidden_root, actor: platform_admin, public_reason: "other").call!
    @platform_hidden_comment = @visible_root.comments.create!(user: other_author, content: "PlatformHiddenCommentNeedle")
    Comments::Hide.new(@platform_hidden_comment, actor: platform_admin, public_reason: "other").call!

    @deleted_root = other_author.jjaeks.create!(group:, content: "DeletedRootNeedle")
    @deleted_root.comments.create!(user: other_author, content: "Preserved comment")
    @deleted_root.destroy_or_tombstone!
  end

  it "finds root and comment authors by name, then includes their complete thread" do
    expect(search_threads("RootNameNeedle").map(&:root)).to eq([ @visible_root ])
    expect(search_threads("CommentNameNeedle").map(&:root)).to eq([ @visible_root ])
    expect(search_threads("CommentNameNeedle").sole.comments.map(&:id)).to include(
      @visible_comment.id, @group_hidden_comment.id, @platform_hidden_comment.id
    )
  end

  it "sorts matching threads by their latest comment even when that comment does not match the search" do
    base_time = 1.day.ago.change(usec: 0)
    first = other_author.jjaeks.create!(group:, content: "ActivityNeedle", created_at: base_time)
    matching_comment = first.comments.create!(user: other_author, content: "ActivityNeedle", created_at: base_time + 1.minute)
    latest_comment = first.comments.create!(user: other_author, content: "Unrelated later body", created_at: base_time + 5.minutes)
    latest_comment.update_columns(hidden_at: base_time + 5.minutes)
    second = other_author.jjaeks.create!(group:, content: "ActivityNeedle", created_at: base_time + 3.minutes)

    threads = search_threads("ActivityNeedle")
    expect(threads.map(&:root)).to eq([ first, second ])
    expect(threads.first.comments.map(&:id)).to eq([ matching_comment.id, latest_comment.id ])
  end

  it "finds visible root and comment bodies" do
    expect(search_threads("VisibleRootNeedle").map(&:root)).to eq([ @visible_root ])
    expect(search_threads("VisibleCommentNeedle").map(&:root)).to eq([ @visible_root ])
  end

  it "finds group-hidden root and comment bodies" do
    expect(search_threads("GroupHiddenRootNeedle").map(&:root)).to eq([ @group_hidden_root ])
    expect(search_threads("GroupHiddenCommentNeedle").map(&:root)).to eq([ @visible_root ])
  end

  it "applies search and status to the same content before including the whole thread" do
    expect(search_threads("VisibleRootNeedle", status: "hidden")).to be_empty
    expect(search_threads("GroupHiddenCommentNeedle", status: "active")).to be_empty
    expect(search_threads("GroupHiddenRootNeedle", status: "hidden").map(&:root)).to eq([ @group_hidden_root ])
    expect(search_threads("GroupHiddenCommentNeedle", status: "hidden").sole.entries).to eq(
      [ @visible_root, @visible_comment, @group_hidden_comment, @platform_hidden_comment ]
    )
    expect(search_threads("Preserved comment", status: "deleted")).to be_empty
    expect(search_threads("Other writer", status: "deleted").map(&:root)).to eq([ @deleted_root ])
  end

  it "finds platform-hidden root and comment bodies in authorized inventories" do
    expect(search_threads("PlatformHiddenRootNeedle").map(&:root)).to eq([ @platform_hidden_root ])
    expect(search_threads("PlatformHiddenCommentNeedle").map(&:root)).to eq([ @visible_root ])
    expect(search_threads("PlatformHiddenRootNeedle", status: "hidden").map(&:root)).to eq([ @platform_hidden_root ])
    expect(search_threads("PlatformHiddenCommentNeedle", status: "hidden").map(&:root)).to eq([ @visible_root ])
  end

  it "applies the context's author email search boundary to roots and comments" do
    expected = search_context == :admin ? [ @visible_root ] : []

    expect(search_threads("root-email-needle@example.com").map(&:root)).to eq(expected)
    expect(search_threads("comment-email-needle@example.com").map(&:root)).to eq(expected)
  end

  it "does not search a deleted root even when its old body remains in the database" do
    @deleted_root.update_columns(content: "DeletedRootNeedle")

    expect(search_threads("DeletedRootNeedle")).to be_empty
  end
end
