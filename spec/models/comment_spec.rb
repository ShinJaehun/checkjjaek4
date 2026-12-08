require "rails_helper"

RSpec.describe Comment, type: :model do
  it "allows 200 code points including whitespace and punctuation and rejects 201" do
    user = User.create!(name: "Reader", email: "comment-length@example.com", password: "password123!")
    jjaek = user.jjaeks.create!(content: "Jjaek")
    comment = described_class.new(user:, jjaek:, content: "한a🙂 !\n" * 33 + "가!")
    expect(comment).to be_valid

    comment.content += "!"
    expect(comment).not_to be_valid
    expect(comment.errors.of_kind?(:content, :too_long)).to be(true)

    comment.content = "a" * 198 + "\r\n🙂"
    expect(comment.content).to eq("a" * 198 + "\n🙂")
    expect(comment).to be_valid
    comment.content += "!"
    expect(comment).not_to be_valid
    comment.content = "가"
    expect(comment).to be_valid
  end

  it "requires content" do
    user = User.create!(name: "Reader", email: "comment@example.com", password: "password123!", password_confirmation: "password123!")
    book = Book.create!(title: "북짹", authors_text: "저자")
    jjaek = create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "Jjaek")
    comment = described_class.new(user:, jjaek:, content: "")

    expect(comment).not_to be_valid
  end

  it "keeps moderation hiding separate from author deletion" do
    user = User.create!(name: "Reader", email: "comment-hidden@example.com", password: "password123!")
    jjaek = user.jjaeks.create!(content: "Jjaek")
    comment = jjaek.comments.create!(user:, content: "Hidden comment")

    comment.update!(hidden_at: Time.current)

    expect(comment.reload).to be_hidden
    expect(comment.content).to eq("Hidden comment")
    expect(comment.jjaek).to eq(jjaek)
  end

  it "advances the edit version for stored content changes and preserves it through moderation" do
    user = User.create!(name: "Reader", email: "comment-version@example.com", password: "password123!")
    jjaek = user.jjaeks.create!(content: "Jjaek")
    comment = jjaek.comments.create!(user:, content: "Original\ncomment")

    expect { comment.update!(content: "Original\r\ncomment") }.not_to change(comment, :edit_version)
    expect { comment.update!(content: "Updated comment") }.to change(comment, :edit_version).by(1)
    expect { comment.update!(hidden_at: Time.current) }.not_to change(comment, :edit_version)
    expect { comment.update!(hidden_at: nil) }.not_to change(comment, :edit_version)
  end
end
