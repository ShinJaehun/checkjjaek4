require "rails_helper"

RSpec.describe "Jjaeks basic flow", type: :request do
  let!(:user) { User.create!(name: "Writer", email: "writer@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:followee) { User.create!(name: "Followee", email: "followee@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:stranger) { User.create!(name: "Stranger", email: "stranger@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:book) { Book.create!(title: "짹의 책", authors_text: "저자") }
  let!(:own_jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: user, content: "My jjaek") }
  let!(:followee_jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: followee, content: "Followee jjaek") }
  let!(:stranger_jjaek) { create_jjaek_with_books(legacy_source_kind: "book", books: [ book ], user: stranger, content: "Stranger jjaek") }

  before do
    user.active_follows.create!(followee:)
  end

  describe "GET /" do
    it "redirects guests to sign in" do
      get root_path

      expect(response).to redirect_to(new_user_session_path)
    end

    it "shows the signed-in user's feed and hides unrelated jjaeks" do
      sign_in user

      get root_path

      expect(response.body).to include("My jjaek")
      expect(response.body).to include("Followee jjaek")
      expect(response.body).not_to include("Stranger jjaek")
    end
  end

  describe "POST /jjaeks" do
    it "creates a jjaek for the current user" do
      sign_in user

      expect {
        post jjaeks_path, params: { jjaek: { content: "Fresh jjaek", visibility: :public_jjaek } }
      }.to change(user.jjaeks, :count).by(1)

      expect(response).to redirect_to(jjaek_path(Jjaek.order(:id).last))
    end
  end

  describe "PATCH /jjaeks/:id" do
    it "updates the current user's jjaek" do
      sign_in user

      patch jjaek_path(own_jjaek), params: { jjaek: { edit_version: own_jjaek.edit_version, content: "Updated jjaek" } }

      expect(response).to redirect_to(jjaek_path(own_jjaek))
      expect(own_jjaek.reload.content).to eq("Updated jjaek")
    end
  end

  describe "DELETE /jjaeks/:id" do
    it "deletes the current user's jjaek" do
      sign_in user

      expect {
        delete jjaek_path(own_jjaek)
      }.to change(Jjaek, :count).by(-1)

      expect(response).to redirect_to(root_path)
    end


    it "tombstones a jjaek with comments and preserves the conversation" do
      comment = own_jjaek.comments.create!(user: stranger, content: "Existing comment")
      sign_in user

      expect { delete jjaek_path(own_jjaek) }.not_to change(Jjaek, :count)

      expect(own_jjaek.reload).to be_deleted
      expect(own_jjaek.content).to eq("")
      expect(own_jjaek.comments).to contain_exactly(comment)
      expect(response).to redirect_to(root_path)
    end
  end
end
