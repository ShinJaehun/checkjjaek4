require "rails_helper"

RSpec.describe MyContentHistoryQuery do
  it "hydrates restricted records with blank hidden bodies and never loads a readable source" do
    owner = User.create!(name: "Owner", email: "history-query-owner@example.com", password: "password123!")
    reader = User.create!(name: "Reader", email: "history-query-reader@example.com", password: "password123!")
    group = Group.create!(group_admin: owner, name: "Former club", lifecycle_status: :active, group_type: :private_group)
    group.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    source = owner.jjaeks.create!(content: "Public source body")
    requote = reader.jjaeks.create!(group:, quoted_jjaek: source, content: "Own visible quote")
    hidden_post = reader.jjaeks.create!(group:, content: "Hidden own post", hidden_at: Time.current)
    hidden_comment = requote.comments.create!(user: reader, content: "Hidden own comment", hidden_at: Time.current)
    own_reply = hidden_post.comments.create!(user: reader, content: "Reply on hidden parent")
    hidden_post.comments.create!(user: owner, content: "Other reply")

    jjaeks = JjaekPolicy::GroupCleanupScope.new(reader, Jjaek).resolve.where(group:)
    comments = CommentPolicy::GroupCleanupScope.new(reader, Comment).resolve.where(jjaeks: { group_id: group.id })
    history = described_class.new(jjaeks:, comments:, sources: Jjaek.all, filters: {}, restricted: true).call

    expect(history.records).to contain_exactly(requote, hidden_post, hidden_comment, own_reply)
    expect(history.records.find { |record| record == requote }.content).to eq("Own visible quote")
    expect(history.records.reject { |record| record == requote }.map(&:content)).to all(be_nil)
    expect(history.source_for(requote)).to be_nil
  end
end
