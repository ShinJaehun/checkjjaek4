require "rails_helper"

RSpec.describe "Sensitive request parameter logging", type: :request do
  let(:author) { User.create!(name: "Author", email: "author@example.com", password: "password123!") }
  let(:reader) { User.create!(name: "Reader", email: "reader@example.com", password: "password123!") }

  context "with a private profile conversation" do
    before do
      BookFriendship.create!(requester: author, addressee: reader, status: :accepted)
      sign_in author
    end

    it "filters a saved jjaek body while storing the submitted text" do
      content = "Private conversation logging example"

      post jjaeks_path, params: { jjaek: { content:, target_user_id: reader.id } }

      expect(response).to redirect_to(root_path)
      expect(author.jjaeks.find_by!(target_user: reader).content).to eq(content)
      expect(request.filtered_parameters.dig("jjaek", "content")).to eq("[FILTERED]")
    end

    it "filters a rejected jjaek body while preserving it in the form" do
      content = "Overlong private conversation " * 8

      expect {
        post jjaeks_path, params: { jjaek: { content:, target_user_id: reader.id } }
      }.not_to change(Jjaek, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(content)
      expect(request.filtered_parameters.dig("jjaek", "content")).to eq("[FILTERED]")
    end

    it "filters a saved comment body while storing the submitted text" do
      conversation = reader.jjaeks.create!(target_user: author, content: "Private conversation")
      content = "Private comment logging example"

      post jjaek_comments_path(conversation), params: { comment: { content: } }

      expect(response).to redirect_to(jjaek_path(conversation))
      expect(conversation.comments.sole.content).to eq(content)
      expect(request.filtered_parameters.dig("comment", "content")).to eq("[FILTERED]")
    end

    it "filters a rejected comment body while preserving it in the form" do
      conversation = reader.jjaeks.create!(target_user: author, content: "Private conversation")
      content = "Overlong private comment " * 9

      expect {
        post jjaek_comments_path(conversation), params: { comment: { content: } }
      }.not_to change(Comment, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(content)
      expect(request.filtered_parameters.dig("comment", "content")).to eq("[FILTERED]")
    end
  end

  context "with an account moderation action" do
    let(:admin) { User.create!(name: "Admin", email: "admin@example.com", password: "password123!", global_admin: true) }

    before { sign_in admin }

    it "filters the saved moderation reason and note while storing the submitted text" do
      Users::SuspendAccount.new(reader, actor: admin, public_reason: "other").call!
      suspension = reader.current_suspension_action
      public_reason = "Account review completed"
      internal_note = "Internal review details"

      post admin_user_account_restorations_path(reader), params: {
        expected_action_id: suspension.id,
        moderation_action: { public_reason:, internal_note: }
      }

      expect(response).to redirect_to(admin_user_path(reader))
      expect(ModerationAction.find_by!(reversal_of: suspension)).to have_attributes(public_reason:, internal_note:)
      expect(request.filtered_parameters.fetch("moderation_action")).to include(
        "public_reason" => "[FILTERED]", "internal_note" => "[FILTERED]"
      )
    end

    it "filters the rejected moderation reason and note when the reason is invalid" do
      public_reason = "Reason outside the allowed suspension reasons"
      internal_note = "Internal note for the rejected action"

      expect {
        post admin_user_account_suspensions_path(reader), params: { moderation_action: { public_reason:, internal_note: } }
      }.not_to change(ModerationAction, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(reader.reload).not_to be_suspended
      expect(response.body).to include(internal_note)
      expect(request.filtered_parameters.fetch("moderation_action")).to include(
        "public_reason" => "[FILTERED]", "internal_note" => "[FILTERED]"
      )
    end
  end
end
