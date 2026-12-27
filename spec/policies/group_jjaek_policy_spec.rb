require "rails_helper"

RSpec.describe JjaekPolicy, "Group Jjaek" do
  let(:group_admin) { User.create!(name: "Group admin", email: "group-jjaek-policy-group_admin@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:member) { User.create!(name: "Member", email: "group-jjaek-policy-member@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:pending_user) { User.create!(name: "Pending", email: "group-jjaek-policy-pending@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:non_member) { User.create!(name: "Non-member", email: "group-jjaek-policy-non-member@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:book) { Book.create!(title: "Group Book", authors_text: "Author") }

  it "allows signed-in non-members to read public group jjaeks and book jjaeks" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    general = group_admin.jjaeks.create!(group:, content: "Public group jjaek")
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Public group book jjaek")

    expect(described_class.new(non_member, general).show?).to be(true)
    expect(described_class.new(non_member, book_jjaek).show?).to be(true)
  end

  it "allows only active members to read approval group jjaeks" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    group.group_memberships.create!(user: member, status: :active)
    group.group_memberships.create!(user: pending_user, status: :pending)
    jjaek = group_admin.jjaeks.create!(group:, content: "Approval group jjaek")

    expect(described_class.new(member, jjaek).show?).to be(true)
    expect(described_class.new(pending_user, jjaek).show?).to be(false)
    expect(described_class.new(non_member, jjaek).show?).to be(false)
  end

  it "allows only active members to read private group jjaeks" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Private group book jjaek")

    expect(described_class.new(member, jjaek).show?).to be(true)
    expect(described_class.new(non_member, jjaek).show?).to be(false)
  end

  it "allows global admin direct inspection without widening the ordinary scope" do
    admin = User.create!(name: "Admin", email: "group-jjaek-admin@example.com", password: "password123!", password_confirmation: "password123!", global_admin: true)
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    jjaek = group_admin.jjaeks.create!(group:, content: "Private content")

    policy = described_class.new(admin, jjaek)

    expect(policy.show?).to be(true)
    expect(policy.update?).to be(false)
    expect(policy.destroy?).to be(false)
    expect(described_class::Scope.new(admin, Jjaek.all).resolve).not_to include(jjaek)
    expect(described_class::GroupContentScope.new(admin, group.jjaeks).resolve).to include(jjaek)
    expect(described_class.new(admin, admin.jjaeks.build(group:, content: "Blocked")).create?).to be(false)

    group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
    expect(described_class::GroupContentScope.new(admin, group.jjaeks).resolve).to include(jjaek)
  end

  it "uses ordinary visibility rules in the group content scope for non-admins" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    jjaek = group_admin.jjaeks.create!(group:, content: "Private content")

    expect(described_class::GroupContentScope.new(non_member, group.jjaeks).resolve).not_to include(jjaek)
  end

  it "applies operation and membership restrictions to ordinary, group, and profile lists" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Public content boundaries")
    group.group_memberships.create!(user: member, status: :active)
    membership = group.group_memberships.create!(user: non_member, status: :active)
    jjaek = group_admin.jjaeks.create!(group:, content: "Membership boundary")
    GroupMemberBans::Ban.new(membership, actor: group_admin, public_reason: "Rule").call!

    expect(described_class.new(non_member, jjaek)).not_to be_show
    [ described_class::Scope, described_class::GroupContentScope, described_class::ProfileScope ].each do |scope_class|
      expect(scope_class.new(non_member, group.jjaeks).resolve).not_to include(jjaek)
    end

    group.update!(operation_suspended_at: Time.current)
    expect(described_class::GroupContentScope.new(member, group.jjaeks).resolve).to include(jjaek)
    expect(described_class::Scope.new(pending_user, Jjaek).resolve).not_to include(jjaek)
    expect(described_class::ProfileScope.new(pending_user, group_admin.jjaeks).resolve).not_to include(jjaek)

    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current, operation_suspended_at: nil)
    group.pending_approval!
    expect(described_class::GroupActivityScope.new(member, Jjaek).resolve).to include(jjaek)
    expect(described_class::GroupContentScope.new(pending_user, group.jjaeks).resolve).not_to include(jjaek)
  end

  it "requires a readable source for ordinary members viewing a hidden group requote tombstone" do
    group = Group.create!(lifecycle_status: :active, group_admin:, name: "Private", group_type: :private_group)
    group.group_memberships.create!(user: member, status: :active)
    group.group_memberships.create!(user: non_member, status: :active)
    source = pending_user.jjaeks.create!(content: "Original post", visibility: :public_jjaek)
    requote = non_member.jjaeks.create!(group:, quoted_jjaek: source, content: "Group discussion")
    requote.comments.create!(user: non_member, content: "Existing comment")
    Jjaeks::Hide.new(requote, actor: group_admin, public_reason: "other").call!
    requote.destroy_or_tombstone!

    expect(described_class.new(member, requote).view_deleted_tombstone?).to be(true)
    expect(described_class::GroupContentScope.new(member, group.jjaeks).resolve).to include(requote)

    platform_admin = User.create!(name: "Platform admin", email: "group-quote-policy-platform@example.com", password: "password123!", global_admin: true)
    Jjaeks::Hide.new(source, actor: platform_admin, public_reason: "other").call!
    requote.reload

    expect(described_class.new(member, requote).view_deleted_tombstone?).to be(false)
    expect(described_class.new(member, requote).show?).to be(false)
    expect(described_class::GroupContentScope.new(member, group.jjaeks).resolve).not_to include(requote)
    [ non_member, group_admin, platform_admin ].each do |viewer|
      expect(described_class.new(viewer, requote).show?).to be(true)
      expect(described_class::GroupContentScope.new(viewer, group.jjaeks).resolve).to include(requote)
    end
  end

  it "scopes group jjaeks by public or active membership access" do
    public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    public_jjaek = group_admin.jjaeks.create!(group: public_group, content: "Public")
    approval_jjaek = group_admin.jjaeks.create!(group: approval_group, content: "Approval")
    private_jjaek = group_admin.jjaeks.create!(group: private_group, content: "Private")
    approval_group.group_memberships.create!(user: non_member, status: :pending)
    private_group.group_memberships.create!(user: non_member, status: :active)

    resolved = described_class::Scope.new(non_member, Jjaek.all).resolve

    expect(resolved).to include(public_jjaek, private_jjaek)
    expect(resolved).not_to include(approval_jjaek)
  end

  it "hides pending and inactive public group jjaeks from nonmembers" do
    pending = Group.create!(group_admin: group_admin, name: "Pending", group_type: :public_group, application_purpose: "Read together")
    inactive = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Inactive", group_type: :public_group)
    inactive.group_memberships.create!(user: member, status: :active)
    pending_jjaek = group_admin.jjaeks.create!(group: pending, content: "Pending")
    inactive_jjaek = group_admin.jjaeks.create!(group: inactive, content: "Inactive")
    inactive.update!(
      lifecycle_status: :inactive,
      closure_reason: "Test closure",
      closed_at: Time.current
    )
    expect(described_class::Scope.new(non_member, Jjaek.all).resolve).not_to include(pending_jjaek, inactive_jjaek)
    expect(described_class::Scope.new(member, Jjaek.all).resolve).to include(inactive_jjaek)
    expect(described_class.new(member, inactive_jjaek).show?).to be(true)
    expect(described_class.new(group_admin, pending_jjaek).show?).to be(false)
  end

  it "allows attachments without shelf registration only when Group writing is allowed" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    membership = group.group_memberships.create!(user: member, status: :active)
    group.group_memberships.create!(user: pending_user, status: :pending)

    expect(described_class.new(member, member.jjaeks.build(group:, content: "Group jjaek")).create?).to be(true)
    expect(described_class.new(member, build_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group:, content: "Group book jjaek")).create?).to be(true)
    expect(described_class.new(pending_user, pending_user.jjaeks.build(group:, content: "Pending")).create?).to be(false)
    expect(described_class.new(non_member, non_member.jjaeks.build(group:, content: "Non-member")).create?).to be(false)
    expect(described_class.new(group_admin, build_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "No shelf entry")).create?).to be(true)

    [ member, group_admin, pending_user, non_member ].each do |writer|
      jjaek = writer.jjaeks.build(group:, content: "Attached book")
      jjaek.jjaek_book_attachments.build(book:, position: 0)
      expect(writer.bookshelf_entries.exists?(book:)).to be(false)
      expect(described_class.new(writer, jjaek).create?).to eq([ member, group_admin ].include?(writer))
    end

    membership.update!(moderation_status: :activity_suspended)
    expect(described_class.new(member, build_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: member, group:, content: "Suspended")).create?).to be(false)
  end

  it "allows an active author to update and destroy a group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Group jjaek")
    policy = described_class.new(member, jjaek)

    expect(policy.update?).to be(true)
    expect(policy.destroy?).to be(true)
  end

  it "allows a former author only to destroy their group jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
    jjaek = member.jjaeks.create!(group:, content: "Old group jjaek")

    expect(described_class.new(member, jjaek).update?).to be(false)
    expect(described_class.new(member, jjaek).destroy?).to be(true)
  end

  it "does not let another member or the group group_admin manage someone else's jjaek" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    group.group_memberships.create!(user: member, status: :active)
    group.group_memberships.create!(user: non_member, status: :active)
    jjaek = member.jjaeks.create!(group:, content: "Member jjaek")

    [ group_admin, non_member ].each do |viewer|
      expect(described_class.new(viewer, jjaek).update?).to be(false)
      expect(described_class.new(viewer, jjaek).destroy?).to be(false)
    end
  end

  it "keeps update and destroy for a regular jjaek" do
    jjaek = group_admin.jjaeks.create!(content: "Regular jjaek")
    policy = described_class.new(group_admin, jjaek)

    expect(policy.update?).to be(true)
    expect(policy.destroy?).to be(true)
  end

  it "does not allow updating, destroying, or requoting a deleted jjaek" do
    jjaek = group_admin.jjaeks.create!(content: "Deleted")
    jjaek.comments.create!(user: member, content: "Existing")
    jjaek.destroy_or_tombstone!
    policy = described_class.new(group_admin, jjaek)

    expect(policy.update?).to be(false)
    expect(policy.destroy?).to be(false)
    expect(policy.requote?).to be(false)
  end

  it "excludes group jjaeks and book jjaeks from FeedScope" do
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    general = group_admin.jjaeks.create!(group:, content: "Group jjaek")
    book_jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: group_admin, group:, content: "Group book jjaek")
    non_member.active_follows.create!(followee: group_admin)
    BookFriendship.create!(requester: non_member, addressee: group_admin, status: :accepted)

    resolved = described_class::FeedScope.new(non_member, Jjaek.all).resolve

    expect(resolved).not_to include(general, book_jjaek)
  end
end
