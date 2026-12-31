require "rails_helper"

RSpec.describe "BookFriendships", type: :request do
  let!(:user) { User.create!(name: "Reader", email: "reader-book-friend@example.com", password: "password123!", password_confirmation: "password123!") }
  let!(:other_user) { User.create!(name: "Other", email: "other-book-friend@example.com", password: "password123!", password_confirmation: "password123!") }

  def friendship_params(friendship, **options)
    { friendship_id: friendship.id, friendship_status: friendship.status, **options }
  end

  def rendered_friendship_params(other)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{user_book_friendship_path(other)}']")
    %w[friendship_id friendship_status].to_h do |field|
      [ field, form.at_css("input[name='#{field}']")["value"] ]
    end
  end

  it "lets a signed-in user request book friendship" do
    sign_in user

    expect {
      post user_book_friendship_path(other_user)
    }.to change(BookFriendship, :count).by(1)
  end

  it "does not create a new request when the addressee opts out" do
    other_user.update!(accepts_book_friend_requests: false)
    sign_in user

    expect { post user_book_friendship_path(other_user) }.not_to change(BookFriendship, :count)
    expect(response).to redirect_to(root_path)
  end

  it "keeps pending and accepted friendship actions available after opt-out" do
    pending = BookFriendship.create!(requester: user, addressee: other_user)
    other_user.update!(accepts_book_friend_requests: false)
    sign_in other_user
    patch user_book_friendship_path(user), params: friendship_params(pending)
    expect(pending.reload).to be_accepted

    delete user_book_friendship_path(user), params: friendship_params(pending)
    expect(BookFriendship.exists?(pending.id)).to be(false)
  end

  it "does not create a reverse request when a pending request exists" do
    BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    expect {
      post user_book_friendship_path(user)
    }.not_to change(BookFriendship, :count)

    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.already_exists"))
  end

  it "does not create a reverse request when an accepted friendship exists" do
    BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    sign_in other_user

    expect {
      post user_book_friendship_path(user)
    }.not_to change(BookFriendship, :count)

    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.already_exists"))
  end

  it "does not create another request in the same direction" do
    BookFriendship.create!(requester: user, addressee: other_user)
    sign_in user

    expect {
      post user_book_friendship_path(other_user)
    }.not_to change(BookFriendship, :count)

    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.already_exists"))
  end

  it "creates a notification for the addressee when requesting book friendship" do
    sign_in user

    expect {
      post user_book_friendship_path(other_user)
    }.to change(Notification, :count).by(1)

    notification = Notification.last
    expect(notification).to be_book_friendship_requested
    expect(notification.recipient).to eq(other_user)
    expect(notification.actor).to eq(user)
    expect(notification.notifiable).to eq(BookFriendship.last)
  end

  it "keeps the pending request and success redirect when inserting its notification fails" do
    sign_in user
    allow(Notification).to receive(:find_or_create_by!).with(hash_including(action: :book_friendship_requested))
      .and_raise(ActiveRecord::RecordNotUnique, "Private database detail")
    allow(Rails.logger).to receive(:error).and_call_original

    expect {
      post user_book_friendship_path(other_user)
    }.not_to change(Notification, :count)

    friendship = BookFriendship.find_by!(requester: user, addressee: other_user)
    expect(friendship).to be_pending
    expect(response).to redirect_to(user_path(other_user))
    expect(flash[:notice]).to eq(I18n.t("book_friendships.notices.created"))
    expect(flash[:alert]).to be_nil
    expect(Rails.logger).to have_received(:error)
      .with("Book friendship notification persistence failed action=book_friendship_requested notifiable_id=#{friendship.id} error=ActiveRecord::RecordNotUnique").once
  end

  it "lets the addressee accept the request" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    patch user_book_friendship_path(user), params: friendship_params(friendship)

    expect(BookFriendship.last).to be_accepted
  end

  it "redirects a deleted received request from the profile without side effects" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    friendship.destroy!
    sign_in other_user
    friendship_count = BookFriendship.count
    notification_count = Notification.count

    patch user_book_friendship_path(user), params: friendship_params(friendship)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_path(user))
    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(BookFriendship.count).to eq(friendship_count)
    expect(Notification.count).to eq(notification_count)
  end

  it "redirects a deleted received request to relationships without side effects" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    friendship.destroy!
    sign_in other_user
    friendship_count = BookFriendship.count
    notification_count = Notification.count

    patch user_book_friendship_path(user), params: friendship_params(friendship, return_to: "relationships")

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(account_relationships_path(tab: "book_friends", page: 1))
    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(BookFriendship.count).to eq(friendship_count)
    expect(Notification.count).to eq(notification_count)
  end

  it "does not accept a reverse pending request through an old received request URL" do
    old_request = BookFriendship.create!(requester: user, addressee: other_user)
    old_request.destroy!
    reverse_request = BookFriendship.create!(requester: other_user, addressee: user)
    sign_in other_user
    friendship_count = BookFriendship.count
    notification_count = Notification.count

    patch user_book_friendship_path(user), params: friendship_params(old_request)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(user_path(user))
    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(reverse_request.reload).to be_pending
    expect(BookFriendship.count).to eq(friendship_count)
    expect(Notification.count).to eq(notification_count)
  end

  it "does not accept a replacement request from the same requester using the old profile form" do
    old_request = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user
    get user_path(user)
    old_params = rendered_friendship_params(user)
    old_request.destroy!
    replacement = BookFriendship.create!(requester: user, addressee: other_user)

    expect { patch user_book_friendship_path(user), params: old_params }.not_to change(Notification, :count)

    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(replacement.reload).to be_pending
  end

  it "does not remove an accepted friendship using the old cancellation form" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in user
    get account_relationships_path(tab: "sent_book_friend_requests")
    old_params = rendered_friendship_params(other_user)
    friendship.accepted!

    expect { delete user_book_friendship_path(other_user), params: old_params }.not_to change(BookFriendship, :count)

    expect(response).to have_http_status(:see_other)
    expect(flash[:alert]).to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(friendship.reload).to be_accepted
  end

  it "uses Pundit for an already accepted received friendship without updating it" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    updated_at = friendship.updated_at
    sign_in other_user
    friendship_count = BookFriendship.count
    notification_count = Notification.count

    patch user_book_friendship_path(user), params: friendship_params(friendship)

    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    expect(flash[:alert]).not_to eq(I18n.t("book_friendships.alerts.stale_action"))
    expect(friendship.reload).to be_accepted
    expect(friendship.updated_at).to eq(updated_at)
    expect(BookFriendship.count).to eq(friendship_count)
    expect(Notification.count).to eq(notification_count)
  end

  it "notifies the original requester when the addressee accepts the same friendship" do
    sign_in user
    post user_book_friendship_path(other_user)
    friendship = BookFriendship.find_by!(requester: user, addressee: other_user)
    request_notification = Notification.find_by!(action: :book_friendship_requested, notifiable: friendship)
    sign_out user
    sign_in other_user

    expect {
      patch user_book_friendship_path(user), params: friendship_params(friendship)
    }.to change(Notification, :count).by(1)

    expect(friendship.reload).to be_accepted
    expect(Notification.find_by!(action: :book_friendship_accepted, notifiable: friendship)).to have_attributes(
      recipient: user, actor: other_user
    )
    expect(request_notification.reload).to be_book_friendship_requested
    expect(response).to redirect_to(user_path(user))
  end

  it "returns to the relationship hub when return_to is relationships" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    patch user_book_friendship_path(user), params: friendship_params(friendship, return_to: "relationships")

    expect(response).to redirect_to(account_relationships_path(tab: "book_friends", page: 1))
    expect(Notification.find_by!(action: :book_friendship_accepted)).to have_attributes(
      recipient: user, actor: other_user
    )
  end

  it "keeps the accepted relationship and Turbo success response when saving its notification fails" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user
    allow(Notification).to receive(:find_or_create_by!).with(hash_including(action: :book_friendship_accepted))
      .and_raise(ActiveRecord::RecordInvalid.new(Notification.new))
    allow(Rails.logger).to receive(:error).and_call_original

    expect {
      patch user_book_friendship_path(user),
            params: friendship_params(friendship, return_to: "relationships", tab: "received_book_friend_requests"),
            headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.not_to change(Notification, :count)

    expect(friendship.reload).to be_accepted
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="relationships-panel"), I18n.t("book_friendships.notices.accepted"))
    expect(Rails.logger).to have_received(:error)
      .with("Book friendship notification persistence failed action=book_friendship_accepted notifiable_id=#{friendship.id} error=ActiveRecord::RecordInvalid").once
  end

  it "updates the selected received tab and all counts when accepting from the relationship hub with Turbo" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    patch user_book_friendship_path(user),
          params: friendship_params(friendship, return_to: "relationships", tab: "received_book_friend_requests"),
          headers: { "Accept" => "text/vnd.turbo-stream.html" }

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(friendship.reload).to be_accepted
    expect(Notification.find_by!(action: :book_friendship_accepted, notifiable: friendship)).to have_attributes(
      recipient: user, actor: other_user
    )
    expect(response.body).to include(%(action="replace" target="relationships-panel"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("relationships.empty.received_book_friend_requests"))
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#relationships-count-book_friends").text).to eq("1")
    expect(page.at_css("#relationships-count-received_book_friend_requests").text).to eq("0")
    get account_relationships_path, params: { tab: "book_friends" }
    expect(Nokogiri::HTML(response.body).at_css("#relationships-grid").text).to include(user.name)
  end

  it "falls back to the user profile for an unknown return_to value" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    patch user_book_friendship_path(user), params: friendship_params(friendship, return_to: "https://example.com")

    expect(response).to redirect_to(user_path(user))
  end

  it "shows a cancel notice when the requester deletes a pending request" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in user

    expect {
      delete user_book_friendship_path(other_user), params: friendship_params(friendship, return_to: "relationships")
    }.not_to change(Notification, :count)

    expect(response).to redirect_to(account_relationships_path(tab: "book_friends", page: 1))
    expect(flash[:notice]).to eq(I18n.t("book_friendships.notices.cancelled"))
  end

  it "updates the sent book friend requests section when cancelling from the relationship hub with Turbo" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in user

    expect {
      delete user_book_friendship_path(other_user),
             params: friendship_params(friendship, return_to: "relationships", tab: "sent_book_friend_requests"),
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookFriendship, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="relationships-panel"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("relationships.empty.sent_book_friend_requests"))
    expect(Nokogiri::HTML(response.body).at_css("#relationships-count-sent_book_friend_requests").text).to eq("0")
  end

  it "shows a reject notice when the addressee deletes a pending request" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    expect {
      delete user_book_friendship_path(user), params: friendship_params(friendship, return_to: "relationships")
    }.not_to change(Notification, :count)

    expect(response).to redirect_to(account_relationships_path(tab: "book_friends", page: 1))
    expect(flash[:notice]).to eq(I18n.t("book_friendships.notices.rejected"))
  end

  it "updates the received book friend requests section when rejecting from the relationship hub with Turbo" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user)
    sign_in other_user

    expect {
      delete user_book_friendship_path(user),
             params: friendship_params(friendship, return_to: "relationships", tab: "received_book_friend_requests"),
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookFriendship, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="relationships-panel"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("relationships.empty.received_book_friend_requests"))
    expect(Nokogiri::HTML(response.body).at_css("#relationships-count-received_book_friend_requests").text).to eq("0")
  end

  it "shows a remove notice when deleting an accepted book friendship" do
    friendship = BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    sign_in user

    expect {
      delete user_book_friendship_path(other_user), params: friendship_params(friendship, return_to: "relationships")
    }.not_to change(Notification, :count)

    expect(response).to redirect_to(account_relationships_path(tab: "book_friends", page: 1))
    expect(flash[:notice]).to eq(I18n.t("book_friendships.notices.removed"))
  end

  it "allows either user to request again after removing an accepted friendship" do
    removed_friendship = BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    sign_in user
    delete user_book_friendship_path(other_user), params: friendship_params(removed_friendship)

    sign_out user
    sign_in other_user

    expect {
      post user_book_friendship_path(user)
    }.to change(BookFriendship, :count).by(1)

    friendship = BookFriendship.last
    expect(friendship.requester).to eq(other_user)
    expect(friendship.addressee).to eq(user)
  end

  it "updates the book friends section when removing a book friendship from the relationship hub with Turbo" do
    BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    sign_in user
    get account_relationships_path(tab: "book_friends")
    form_params = rendered_friendship_params(other_user)

    expect {
      delete user_book_friendship_path(other_user),
             params: form_params.merge(return_to: "relationships"),
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookFriendship, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="relationships-panel"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).to include(I18n.t("relationships.empty.book_friends"))
    expect(Nokogiri::HTML(response.body).at_css("#relationships-count-book_friends").text).to eq("0")
  end

  it "keeps remaining book friends when removing one book friendship from the relationship hub with Turbo" do
    remaining_user = User.create!(name: "Remaining Friend", email: "remaining-book-friend@example.com", password: "password123!", password_confirmation: "password123!")
    friendship = BookFriendship.create!(requester: user, addressee: other_user, status: :accepted)
    BookFriendship.create!(requester: user, addressee: remaining_user, status: :accepted)
    sign_in user

    expect {
      delete user_book_friendship_path(other_user),
             params: friendship_params(friendship, return_to: "relationships"),
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(BookFriendship, :count).by(-1)

    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include(%(action="replace" target="relationships-panel"))
    expect(response.body).to include(%(action="update" target="flash-messages"))
    expect(response.body).not_to include(other_user.name)
    expect(response.body).to include(remaining_user.name)
  end
end
