require "rails_helper"

RSpec.describe "Registration invitations", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let!(:admin) { User.create!(name: "Admin", email: "invite-admin@example.com", password: "password123!", global_admin: true) }
  let!(:reader) { User.create!(name: "Reader", email: "reader@example.com", password: "password123!") }

  def issue_invitation(email = "new-reader@example.com")
    invitation = RegistrationInvitation.new(email:, invited_by: admin)
    token = invitation.issue_token!
    invitation.save!
    [ invitation, token ]
  end

  def registration_attributes(email = "new-reader@example.com")
    { name: "New Reader", handle: "new_reader", email:, password: "password123!",
      password_confirmation: "password123!", terms_accepted: "1" }
  end

  def delivered_token
    mail = ActionMailer::Base.deliveries.last
    url = mail.text_part.body.decoded[/https?:\/\/\S+/]
    URI.decode_www_form(URI(url).query).to_h.fetch("invitation_token")
  end

  it "restricts invitation management to a global admin" do
    invitation, = issue_invitation("protected@example.com")
    get admin_registration_invitations_path
    expect(response).to redirect_to(new_user_session_path)
    post resend_admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(new_user_session_path)
    delete admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(new_user_session_path)
    post admin_registration_invitations_path, params: { registration_invitation: { email: "blocked@example.com" } }
    expect(response).to redirect_to(new_user_session_path)

    sign_in reader
    get admin_registration_invitations_path
    expect(response).to redirect_to(root_path)
    post resend_admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(root_path)
    delete admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(root_path)
    expect(invitation.reload.canceled_at).to be_nil
    expect {
      post admin_registration_invitations_path, params: { registration_invitation: { email: "blocked@example.com" } }
    }.not_to change(RegistrationInvitation, :count)
    expect(response).to redirect_to(root_path)

    sign_in admin
    get admin_registration_invitations_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    heading = page.at_css("main header h1")
    expect(heading.parent.at_css("p").text.strip).to eq("이메일로 가입 초대를 보내고 상태를 확인합니다. 초대 링크는 7일 동안 유효합니다.")
  end

  it "sends an email while storing only the token digest and normalized address" do
    sign_in admin

    expect {
      post admin_registration_invitations_path, params: { registration_invitation: { email: "  NEW@Example.COM  " } }
    }.to change(RegistrationInvitation, :count).by(1)

    invitation = RegistrationInvitation.last
    mail = ActionMailer::Base.deliveries.last
    token = delivered_token
    expect(invitation.email).to eq("new@example.com")
    expect(invitation.token_digest).to eq(RegistrationInvitation.digest(token))
    expect(invitation.token_digest).not_to eq(token)
    expect(mail.to).to eq([ "new@example.com" ])
    expect(mail.from).to eq([ "account@jjaek.kr" ])
    expect(mail[:from].decoded).to include("책짹")
    expect(mail.reply_to).to eq([ "support@jjaek.kr" ])
    expect(mail.html_part.body.decoded).to include("invitation_token=")
    expect(mail.text_part.body.decoded).to include("invitation_token=")
    parsed_mail = Mail.read_from_string(mail.to_s)
    logo = parsed_mail.attachments["bookjjaek-logo.png"]
    expect(logo).to be_present
    expect(logo.mime_type).to eq("image/png")
    expect(logo.content_disposition).to start_with("inline")
    expect(logo.url).to start_with("cid:")
    expect(logo.body.decoded).to eq(File.binread(Rails.root.join("app/assets/images/logo/logo_black_mini.png")))
    logo_image = Nokogiri::HTML(parsed_mail.html_part.body.decoded).at_css("img[src^='cid:']")
    expect(logo_image).to be_present
    expect(logo_image["src"]).to eq(logo.url)
    expect(logo_image["alt"]).to eq("책짹")
    expect(invitation.expires_at).to be_within(1.minute).of(7.days.from_now)
    korean_expiry = I18n.l(invitation.expires_at.in_time_zone("Asia/Seoul"), locale: :ko, format: :long)
    expect(korean_expiry).to match(/\A\d{4}년 \d{1,2}월 \d{1,2}일 \d{2}:\d{2}\z/)
    expect(parsed_mail.html_part.body.decoded.force_encoding(Encoding::UTF_8)).to include(korean_expiry)
    expect(parsed_mail.text_part.body.decoded.force_encoding(Encoding::UTF_8)).to include(korean_expiry)

    post admin_registration_invitations_path, params: { registration_invitation: { email: "new@example.com" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(RegistrationInvitation.where(email: "new@example.com").count).to eq(1)

    post admin_registration_invitations_path, params: { registration_invitation: { email: reader.email } }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "shows the same invitations and authorized actions in the table and cards" do
    pending_invitation, = issue_invitation("long-invited-reader-address@example.com")
    expired_invitation, = issue_invitation("expired@example.com")
    expired_invitation.update!(expires_at: 1.day.ago)
    canceled_invitation, = issue_invitation("canceled@example.com")
    canceled_invitation.cancel!
    used_invitation, = issue_invitation("used@example.com")
    used_invitation.update!(consumed_at: Time.current, user: reader)
    sign_in admin

    get admin_registration_invitations_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    rows = page.css("tbody tr[id^='registration_row_']")
    cards = page.css("#registration-invitation-cards > li")
    expect(cards.map { |card| card["id"].sub("registration_card_", "registration_row_") }).to eq(rows.map { |row| row["id"] })

    [ pending_invitation, expired_invitation, canceled_invitation, used_invitation ].each do |invitation|
      row = page.at_css("#registration_row_registration_invitation_#{invitation.id}")
      card = page.at_css("#registration_card_registration_invitation_#{invitation.id}")
      expected_actions = if invitation == canceled_invitation || invitation == used_invitation
        []
      else
        [ [ resend_admin_registration_invitation_path(invitation), nil ],
          [ admin_registration_invitation_path(invitation), "delete" ] ]
      end
      [ row, card ].each do |entry|
        expect(entry.text).to include(invitation.email, I18n.t("registration_invitations.status.#{invitation.status}"),
                                      I18n.l(invitation.expires_at, format: :short))
        actions = entry.css("form").map { |form| [ form["action"], form.at_css("input[name='_method']")&.attr("value") ] }
        expect(actions).to eq(expected_actions)
      end
    end
  end

  it "keeps a failed invitation available for resend and shows how to retry" do
    sign_in admin
    allow(RegistrationInvitationMailer).to receive(:raise_delivery_errors).and_return(false)
    attempts = 0
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_wrap_original do |deliver, message|
      attempts += 1
      raise Timeout::Error, "SMTP timed out" if attempts == 1

      deliver.call(message)
    end

    expect {
      post admin_registration_invitations_path, params: { registration_invitation: { email: "failure@example.com" } }
    }.to change(RegistrationInvitation, :count).by(1)

    invitation = RegistrationInvitation.find_by!(email: "failure@example.com")
    expect(invitation).to be_active
    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(admin_registration_invitations_path)
    expect(flash[:notice]).to be_nil

    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('[role="alert"]').text).to include(I18n.t("registration_invitations.errors.delivery_failed"))
    expect(page.at_css(%(form[action="#{resend_admin_registration_invitation_path(invitation)}"]))).to be_present

    expect {
      post resend_admin_registration_invitation_path(invitation)
    }.not_to change(RegistrationInvitation, :count)
    expect(flash[:notice]).to eq(I18n.t("registration_invitations.notices.resent"))
    expect(RegistrationInvitation.find_by_token(delivered_token)).to eq(invitation)
  end

  it "reports a failed resend without restoring the old invitation token" do
    invitation, old_token = issue_invitation
    sign_in admin
    delivery = double("mail delivery")
    allow(delivery).to receive(:deliver_now).and_raise(Timeout::Error, "SMTP timed out")
    allow(RegistrationInvitationMailer).to receive(:invite).and_return(delivery)

    expect {
      post resend_admin_registration_invitation_path(invitation)
    }.not_to change(RegistrationInvitation, :count)

    expect(response).to have_http_status(:see_other)
    expect(response).to redirect_to(admin_registration_invitations_path)
    expect(flash[:alert]).to eq(I18n.t("registration_invitations.errors.delivery_failed"))
    expect(flash[:notice]).to be_nil
    expect(invitation.reload).to be_active
    expect(RegistrationInvitation.find_by_token(old_token)).to be_nil
  end

  it "uses an HTTPS registration link when the mailer has production URL options" do
    invitation, token = issue_invitation
    original_options = RegistrationInvitationMailer.default_url_options
    RegistrationInvitationMailer.default_url_options = { host: "jjaek.kr", protocol: "https" }

    mail = RegistrationInvitationMailer.invite(invitation, token).deliver_now
    expect(mail.html_part.body.decoded).to include("https://jjaek.kr/users/sign_up?invitation_token=")
    expect(mail.text_part.body.decoded).to include("https://jjaek.kr/users/sign_up?invitation_token=")
  ensure
    RegistrationInvitationMailer.default_url_options = original_options
  end

  it "rejects a token rotated after sign-up looked up the invitation" do
    invitation, token = issue_invitation
    new_digest = nil
    allow(RegistrationInvitation).to receive(:find_by_token).with(token).and_wrap_original do |original, submitted_token|
      original.call(submitted_token).tap do
        invitation.with_lock { invitation.resend_token! }
        new_digest = invitation.token_digest
      end
    end

    expect {
      post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    }.not_to change(User, :count)

    expect(response).to have_http_status(:forbidden)
    expect(invitation.reload).to have_attributes(token_digest: new_digest, consumed_at: nil, user_id: nil)
    expect(new_digest).not_to eq(RegistrationInvitation.digest(token))
    expect(response.body).not_to include(token, new_digest)
  end

  it "invalidates the old link on resend and both links on cancel" do
    invitation, old_token = issue_invitation
    sign_in admin

    post resend_admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(admin_registration_invitations_path)
    expect(RegistrationInvitation.find_by_token(old_token)).to be_nil
    new_token = delivered_token
    new_digest = invitation.reload.token_digest

    delete admin_registration_invitation_path(invitation)
    expect(response).to redirect_to(admin_registration_invitations_path)
    expect(invitation.reload).to have_attributes(canceled_at: be_present)
    expect(invitation.token_digest).to eq(new_digest)
    sign_out admin
    get new_user_registration_path(invitation_token: old_token)
    expect(response).to redirect_to(new_user_session_path)
    get new_user_registration_path(invitation_token: new_token)
    expect(response).to redirect_to(new_user_session_path)

    sign_in admin
    expect {
      post admin_registration_invitations_path, params: { registration_invitation: { email: invitation.email } }
    }.to change(RegistrationInvitation, :count).by(1)
  end

  it "blocks missing, expired, consumed and canceled links" do
    invitation, token = issue_invitation
    post user_registration_path, params: { user: registration_attributes }
    expect(response).to have_http_status(:forbidden)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('[role="alert"]').text).to include(I18n.t("registration_invitations.errors.unusable"))
    expect(page.at_css(%(form[action="#{user_registration_path}"]))).to be_nil
    expect(User.find_by(email: "new-reader@example.com")).to be_nil

    travel_to 8.days.from_now do
      get new_user_registration_path(invitation_token: token)
      expect(response).to redirect_to(new_user_session_path)
      post user_registration_path, params: { invitation_token: token, user: registration_attributes }
      expect(response).to have_http_status(:forbidden)
    end

    invitation.update!(canceled_at: Time.current)
    post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    expect(response).to have_http_status(:forbidden)
  end

  %i[canceled expired resent].each do |state|
    it "explains a #{state} invitation on Turbo submission after opening a valid sign-up form" do
      invitation, token = issue_invitation
      get new_user_registration_path(invitation_token: token)
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css(%(form[action="#{user_registration_path}"]))).to be_present

      case state
      when :canceled
        invitation.cancel!
      when :expired
        invitation.update!(expires_at: 1.second.ago)
      when :resent
        invitation.resend_token!
      end

      I18n.with_locale(:en) do
        expect {
          post user_registration_path, params: { invitation_token: token, user: registration_attributes },
                                       headers: { "ACCEPT" => "text/vnd.turbo-stream.html, text/html" }
        }.not_to change(User, :count)

        expect(response).to have_http_status(:forbidden)
        expect(response.media_type).to eq("text/html")
        page = Nokogiri::HTML(response.body)
        messages = page.css('[role="alert"]').map { |alert| alert.text.strip }
        expect(messages).to eq([ I18n.t("registration_invitations.errors.unusable") ])
        expect(page.at_css(%(form[action="#{user_registration_path}"]))).to be_nil
        expect(response.body).not_to include(token, invitation.token_digest)
      end
      expect(invitation.reload.consumed_at).to be_nil
    end
  end

  it "does not reopen an anonymized expired invitation for registration" do
    invitation, token = issue_invitation
    invitation.update!(expires_at: 31.days.ago)
    RegistrationInvitations::AnonymizeDueEmails.new.call

    expect(invitation.reload.email).to eq(invitation.anonymized_email)
    get new_user_registration_path(invitation_token: token)
    expect(response).to redirect_to(new_user_session_path)

    expect {
      post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    }.not_to change(User, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it "binds the account email to the invitation and consumes it with the user" do
    invitation, token = issue_invitation
    get new_user_registration_path(invitation_token: token)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("new-reader@example.com")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('input[name="user[terms_accepted]"][type="checkbox"]')).to be_present
    expect(page.at_css(%(a[href="#{terms_of_service_path}"]))).to be_present
    expect(page.at_css(%(a[href="#{privacy_policy_path}"]))).to be_present

    expect {
      post user_registration_path, params: { invitation_token: token,
        user: registration_attributes("spoof@example.com").merge(global_admin: true,
          terms_version: "spoofed", terms_accepted_at: 1.year.ago) }
    }.to change(User, :count).by(1)
    expect(response).to redirect_to(root_path)
    expect(flash[:notice]).to eq("회원가입이 완료되었습니다.")
    user = User.find_by!(email: "new-reader@example.com")
    expect(user).not_to be_global_admin
    expect(User.exists?(email: "spoof@example.com")).to be(false)
    expect(invitation.reload.user).to eq(user)
    expect(invitation.consumed_at).to be_present
    expect(user.terms_version).to eq(User::TERMS_VERSION)
    expect(user.terms_accepted_at).to be_within(1.minute).of(Time.current)

    sign_out user
    post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    expect(response).to have_http_status(:forbidden)
  end

  it "rejects invitation sign-up without terms acceptance and keeps the invitation usable" do
    invitation, token = issue_invitation

    expect {
      post user_registration_path, params: { invitation_token: token,
        user: registration_attributes.except(:terms_accepted) }
    }.not_to change(User, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("legal.registration.consent_required"))
    expect(invitation.reload.consumed_at).to be_nil
  end

  it "does not allow a signed-in admin to register another user" do
    invitation, token = issue_invitation
    sign_in admin

    get new_user_registration_path(invitation_token: token)
    expect(response).to redirect_to(admin_root_path)
    expect(flash[:alert]).to eq("이미 로그인되어 있습니다.")

    expect {
      post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    }.not_to change(User, :count)
    expect(invitation.reload.consumed_at).to be_nil
  end

  it "preserves the invitation when User validation fails or the address already belongs to a member" do
    invitation, token = issue_invitation
    post user_registration_path, params: { invitation_token: token, user: registration_attributes.merge(handle: "") }
    expect(response).to have_http_status(:unprocessable_content)
    expect(invitation.reload.consumed_at).to be_nil

    invitation.update!(email: reader.email)
    post user_registration_path, params: { invitation_token: token, user: registration_attributes }
    expect(response).to have_http_status(:unprocessable_content)
    expect(invitation.reload.consumed_at).to be_nil
  end

  it "keeps existing member login available" do
    post user_session_path, params: { user: { email: reader.email, password: "password123!" } }
    expect(response).to redirect_to(root_path)
  end
end
