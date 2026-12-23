require "rails_helper"

RSpec.describe "Authentication", type: :request do
  def registration_token(email)
    admin = User.find_or_create_by!(email: "invitation-spec-admin@example.com") do |user|
      user.name = "Invitation Admin"
      user.password = "password123!"
      user.global_admin = true
    end
    invitation = RegistrationInvitation.new(email:, invited_by: admin)
    token = invitation.issue_token!
    invitation.save!
    token
  end

  it "uses the branded PNG favicon through the asset pipeline" do
    get new_user_session_path

    expect(response).to have_http_status(:ok)
    icons = Nokogiri::HTML(response.body).css("head link[rel='icon']")
    expect(icons.size).to eq(1)
    expect(icons.first["href"]).to eq(ActionController::Base.helpers.asset_path("logo/checkjjaek_favicon_32.png"))
    expect(icons.first["type"]).to eq("image/png")
    expect(icons.first["sizes"]).to eq("32x32")
    expect(response.body).not_to include('href="/icon.png"', 'href="/icon.svg"')
  end

  it "shows the English handle requirement and permanent profile address guidance on registration" do
    I18n.with_locale(:ko) do
      get new_user_registration_path(invitation_token: registration_token("guidance@example.com"))

      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("label[for='user_handle']").text).to eq("공개 주소 이름 (영문)")
      expect(response.body).to include("영문자로 시작하는 3~30자의 영문자·숫자·밑줄(_)을 사용하세요. 한글과 공백은 사용할 수 없습니다.")
      expect(response.body).to include(I18n.t("user_handle.guidance"))
    end
  end

  describe "POST /users" do
    it "creates a user and redirects to the home feed" do
      token = registration_token("new-reader@example.com")
      expect {
        post user_registration_path, params: { invitation_token: token,
          user: {
            name: "New Reader",
            handle: "new_reader",
            email: "new-reader@example.com",
            password: "password123!",
            password_confirmation: "password123!",
            terms_accepted: "1"
          }
        }
      }.to change(User, :count).by(1)

      expect(response).to redirect_to(root_path)
      expect(User.find_by!(email: "new-reader@example.com").handle).to eq("new_reader")
    end

    it "requires a handle for public registration" do
      token = registration_token("no-handle@example.com")
      expect {
        post user_registration_path, params: { invitation_token: token,
          user: { name: "No Handle", email: "no-handle@example.com", password: "password123!",
                  password_confirmation: "password123!", terms_accepted: "1" }
        }
      }.not_to change(User, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("No Handle")
      page = Nokogiri::HTML(response.body)
      expect(page.css('[role="alert"]').size).to eq(1)
      expect(page.at_css('#user_errors[role="alert"]')).to be_present
      handle = page.at_css('input[name="user[handle]"]')
      expect(handle["aria-invalid"]).to eq("true")
      expect(handle["aria-describedby"].split).to eq(%w[user_handle_hint user_handle_guidance user_handle_errors])
      expect(page.at_css("#user_handle_errors").text.strip).not_to be_empty
      expect(page.at_css(%(label[for="#{handle['id']}"]))).to be_present
      %w[name password password_confirmation].each do |attribute|
        expect(page.at_css(%(input[name="user[#{attribute}]"]))["aria-invalid"]).to be_nil
      end
      expect(page.css('input[type="password"]').map { |input| input["value"] }).to all(be_blank)
      expect(page.at_css("#flash-messages").text.strip).to be_empty
    end

    it "shows the exact Korean duplicate-handle message with its field error connection" do
      User.create!(name: "Existing Reader", email: "existing-handle@example.com", password: "password123!", handle: "used_handle")
      token = registration_token("duplicate-handle@example.com")

      I18n.with_locale(:ko) do
        expect {
          post user_registration_path, params: { invitation_token: token,
            user: { name: "New Reader", handle: "USED_HANDLE", password: "password123!",
                    password_confirmation: "password123!", terms_accepted: "1" }
          }
        }.not_to change(User, :count)

        expect(response).to have_http_status(:unprocessable_content)
        page = Nokogiri::HTML(response.body)
        expect(page.at_css('#user_errors[role="alert"] #user_handle_errors').text).to eq("이미 사용 중인 공개 주소입니다.")
        handle = page.at_css('input[name="user[handle]"]')
        expect(handle["aria-invalid"]).to eq("true")
        expect(handle["aria-describedby"].split).to include("user_handle_errors")
      end
    end

    it "does not permit global admin or teacher qualification through registration params" do
      post user_registration_path, params: { invitation_token: registration_token("regular-reader@example.com"),
        user: {
          name: "Regular Reader",
          handle: "regular_reader",
          email: "regular-reader@example.com",
          password: "password123!",
          password_confirmation: "password123!",
          terms_accepted: "1",
          global_admin: true,
          teacher: true
        }
      }

      user = User.find_by!(email: "regular-reader@example.com")
      expect(user).not_to be_global_admin
      expect(user).not_to be_teacher
    end
  end

  describe "POST /users/sign_in" do
    it "signs in and redirects to the home feed" do
      user = User.create!(
        name: "Signed In Reader",
        email: "signed-in@example.com",
        password: "password123!",
        password_confirmation: "password123!"
      )

      post user_session_path, params: {
        user: {
          email: user.email,
          password: "password123!"
        }
      }

      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("로그인되었습니다.")
      follow_redirect!
      expect(response.body).to include("로그인되었습니다.")
      page = Nokogiri::HTML(response.body)
      expect(page.css("#flash-messages").size).to eq(1)
      notice = page.at_css("#flash-messages [role='status']")
      expect(notice.text.strip).to eq("로그인되었습니다.")
      expect(notice["class"].split).to include("border-green-200", "bg-green-50", "text-green-800")
      expect(page.css("#flash-messages [role='alert']")).to be_empty
    end

    it "shows the same generic message for an unknown email and a wrong password" do
      User.create!(name: "Reader", email: "reader@example.com", password: "password123!")

      [ "reader@example.com", "missing@example.com" ].each do |email|
        post user_session_path, params: { user: { email:, password: "wrong-password" } }, headers: { "ACCEPT" => "text/html" }
        expect(response.body).to include(I18n.t("auth.alerts.invalid_credentials"))
        page = Nokogiri::HTML(response.body)
        expect(page.css("#flash-messages").size).to eq(1)
        alert = page.at_css("#flash-messages [role='alert']")
        expect(alert.text.strip).to eq(I18n.t("auth.alerts.invalid_credentials"))
        expect(alert["class"].split).to include("border-red-200", "bg-red-50", "text-red-800")
        expect(page.css("#flash-messages [role='status']")).to be_empty
      end
    end

    it "shows the public suspension reason only after correct credentials" do
      user = User.create!(name: "Suspended", email: "suspended-sign-in@example.com", password: "password123!", suspended_at: Time.current)
      actor = User.create!(name: "Admin", email: "suspension-login-admin@example.com", password: "password123!", global_admin: true)
      ModerationAction.create!(target: user, actor:, action_type: :suspend, public_reason: "PUBLIC_SUSPENSION_REASON")

      post user_session_path, params: { user: { email: user.email, password: "password123!" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("auth.alerts.suspended", reason: "PUBLIC_SUSPENSION_REASON"))
      expect(response).not_to redirect_to(root_path)

      post user_session_path, params: { user: { email: user.email, password: "wrong-password" } }

      expect(response.body).not_to include("PUBLIC_SUSPENSION_REASON")
      expect(response.body).not_to include(I18n.t("auth.alerts.suspended_fallback"))
    end

    it "shows the localized label for a predefined suspension reason" do
      user = User.create!(name: "Suspended", email: "keyed-suspension-sign-in@example.com", password: "password123!", suspended_at: Time.current)
      actor = User.create!(name: "Admin", email: "keyed-suspension-admin@example.com", password: "password123!", global_admin: true)
      ModerationAction.create!(target: user, actor:, action_type: :suspend, public_reason: "spam_or_manipulation")

      post user_session_path, params: { user: { email: user.email, password: "password123!" } }

      expect(response.body).to include(I18n.t("auth.alerts.suspended", reason: I18n.t("users.suspension_reasons.spam_or_manipulation")))
      expect(response.body).not_to include("spam_or_manipulation")
    end

    it "uses a generic suspension message when the audit row is unexpectedly missing" do
      user = User.create!(name: "Suspended", email: "suspended-fallback@example.com", password: "password123!", suspended_at: Time.current)

      post user_session_path, params: { user: { email: user.email, password: "password123!" } }

      expect(response.body).to include(I18n.t("auth.alerts.suspended_fallback"))
    end
  end

  it "ends an existing suspended session before the next request can mutate data" do
    user = User.create!(name: "Existing Session", email: "suspended-session@example.com", password: "password123!")
    actor = User.create!(name: "Admin", email: "suspended-session-admin@example.com", password: "password123!", global_admin: true)
    sign_in user
    Users::SuspendAccount.new(user, actor:, public_reason: "other").call!

    expect {
      post jjaeks_path, params: { jjaek: { content: "BLOCKED_SUSPENDED_MUTATION" } }
    }.not_to change(Jjaek, :count)

    expect(response).to redirect_to(new_user_session_path)
    expect(flash[:alert]).to include(I18n.t("users.suspension_reasons.other"))

    get root_path
    expect(response).to redirect_to(new_user_session_path)
  end

  it "removes admin access from an existing session while retaining ordinary access" do
    admin = User.create!(name: "Role session admin", email: "role-session-admin@example.com", password: "password123!", global_admin: true)
    other_admin = User.create!(name: "Remaining admin", email: "role-session-remaining@example.com", password: "password123!", global_admin: true)
    reader = User.create!(name: "Reader", email: "role-session-reader@example.com", password: "password123!")
    sign_in admin

    get admin_users_path
    expect(response).to have_http_status(:ok)

    GlobalAdminRoles::Change.new(
      user_id: admin.id, action: :revoke, reason: "Staffing change",
      operator_uid: 1000, operator_account: "deploy", server_hostname: "app-server",
      execution_id: SecureRandom.uuid
    ).call!
    expect(other_admin.reload).to be_global_admin

    get admin_users_path
    expect(response).to redirect_to(root_path)
    expect {
      post admin_user_account_suspensions_path(reader), params: { moderation_action: { public_reason: "other" } }
    }.not_to change(ModerationAction, :count)
    expect(response).to redirect_to(root_path)

    get root_path
    expect(response).to have_http_status(:ok)
    expect {
      post jjaeks_path, params: { jjaek: { content: "Ordinary access after role revocation" } }
    }.to change(Jjaek, :count).by(1)
  end

  it "does not restore admin access from a remember-me cookie after revocation" do
    admin = User.create!(name: "Remembered admin", email: "role-remember-admin@example.com", password: "password123!", global_admin: true)
    User.create!(name: "Remaining admin", email: "role-remember-remaining@example.com", password: "password123!", global_admin: true)

    post user_session_path, params: {
      user: { email: admin.email, password: "password123!", remember_me: "1" }
    }
    remember_cookie = Array(response.headers.fetch("Set-Cookie")).flat_map { |value| value.to_s.split("\n") }
      .find { |cookie| cookie.start_with?("remember_user_token=") }
      &.split(";", 2)&.first
    expect(remember_cookie).to be_present

    remembered_session = ActionDispatch::Integration::Session.new(Rails.application)
    remembered_session.get(admin_users_path, headers: { "Cookie" => remember_cookie })
    expect(remembered_session.response).to have_http_status(:ok)

    GlobalAdminRoles::Change.new(
      user_id: admin.id, action: :revoke, reason: "Staffing change",
      operator_uid: 1000, operator_account: "deploy", server_hostname: "app-server",
      execution_id: SecureRandom.uuid
    ).call!

    revoked_session = ActionDispatch::Integration::Session.new(Rails.application)
    revoked_session.get(admin_users_path, headers: { "Cookie" => remember_cookie })
    expect(revoked_session.response).to redirect_to(root_path)
    revoked_session.get(root_path)
    expect(revoked_session.response).to have_http_status(:ok)
  end

  it "keeps a suspended author's existing public content visible" do
    author = User.create!(name: "Suspended Author", email: "suspended-content-author@example.com", password: "password123!", suspended_at: Time.current)
    viewer = User.create!(name: "Viewer", email: "suspended-content-viewer@example.com", password: "password123!")
    jjaek = author.jjaeks.create!(content: "VISIBLE_SUSPENDED_AUTHOR_CONTENT")
    sign_in viewer

    get jjaek_path(jjaek)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("VISIBLE_SUSPENDED_AUTHOR_CONTENT")
  end

  describe "PATCH /users" do
    it "does not permit global admin or teacher qualification through account update params" do
      user = User.create!(name: "Reader", email: "account-update-reader@example.com", password: "password123!", password_confirmation: "password123!")
      sign_in user

      patch user_registration_path, params: {
        user: { name: "Updated Reader", global_admin: true, teacher: true, current_password: "password123!" }
      }

      expect(user.reload).not_to be_global_admin
      expect(user).not_to be_teacher
    end

    it "ends a suspended existing session before a Devise account update" do
      user = User.create!(name: "Original Name", email: "suspended-account-update@example.com", password: "password123!")
      actor = User.create!(name: "Admin", email: "suspended-account-update-admin@example.com", password: "password123!", global_admin: true)
      sign_in user
      Users::SuspendAccount.new(user, actor:, public_reason: "other").call!

      patch user_registration_path, params: {
        user: { name: "Blocked Name", current_password: "password123!" }
      }

      expect(response).to redirect_to(new_user_session_path)
      expect(user.reload.name).to eq("Original Name")

      get root_path
      expect(response).to redirect_to(new_user_session_path)
    end
  end

  %i[patch put].each do |method|
    it "redirects the legacy #{method.to_s.upcase} account update without changing account settings" do
      user = User.create!(name: "Reader", email: "legacy-update-reader@example.com", password: "password123!")
      original_password_digest = user.encrypted_password
      sign_in user

      public_send(method, user_registration_path, params: {
        user: { name: "Changed", email: "other-address@example.com", current_password: "password123!", password: "newpassword123!" }
      })

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(account_settings_path)
      expect(user.reload).to have_attributes(name: "Reader", email: "legacy-update-reader@example.com", encrypted_password: original_password_digest)
    end
  end

  describe "DELETE /users/sign_out" do
    it "signs out and redirects to the sign-in page" do
      user = User.create!(
        name: "Signed Out Reader",
        email: "signed-out@example.com",
        password: "password123!",
        password_confirmation: "password123!"
      )
      sign_in user

      delete destroy_user_session_path

      expect(response).to redirect_to(new_user_session_path)
      expect(flash[:notice]).to eq("로그아웃되었습니다.")
      follow_redirect!
      expect(response.body).to include("로그아웃되었습니다.")

      delete destroy_user_session_path
      expect(flash[:notice]).to eq("이미 로그아웃되었습니다.")
    end
  end
end
