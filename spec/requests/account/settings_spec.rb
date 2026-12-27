require "rails_helper"

RSpec.describe "Settings", type: :request do
  include ActiveJob::TestHelper

  let!(:user) { User.create!(name: "Reader", email: "settings-reader@example.com", password: "password123!") }

  def png_upload(index = 1)
    path = Rails.root.join("app/assets/images/avatars/user_profile_#{index.to_s.rjust(2, '0')}_128.png")
    Rack::Test::UploadedFile.new(path, "image/png")
  end

  [
    [ Account::SettingsController, :with_settings_lock, :account_settings_path ],
    [ Users::RegistrationsController, :with_active_user_lock, :user_registration_path ]
  ].each do |controller, lock_method, path_helper|
    it "preserves the anonymous name if withdrawal finishes during #{controller.name} update" do
      sign_in user
      allow_any_instance_of(controller).to receive(lock_method).and_wrap_original do |original, &action|
        Users::WithdrawAccount.new(User.find(user.id), current_password: "password123!").call!
        original.call(&action)
      end

      patch public_send(path_helper), params: { user: { name: "Former identity", current_password: "password123!" } }

      expect(response).to redirect_to(root_path)
      expect(user.reload).to be_withdrawn
      expect(user.name).to eq(User::WITHDRAWN_NAME)
    end
  end

  it "purges the staged avatar if withdrawal finishes before the attachment is saved" do
    sign_in user
    staged_blob_id = nil
    allow(ActiveStorage::Blob.service).to receive(:upload).and_wrap_original do |original, key, io, **options|
      original.call(key, io, **options)
      staged_blob_id = ActiveStorage::Blob.find_by!(key:).id
      Users::WithdrawAccount.new(User.find(user.id), current_password: "password123!").call!
    end

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
    end

    expect(response).to redirect_to(root_path)
    expect(user.reload).to be_withdrawn
    expect(user.avatar).not_to be_attached
    expect(staged_blob_id).to be_present
    expect(ActiveStorage::Blob.exists?(staged_blob_id)).to be(false)
  end

  [ false, true ].each do |authenticated|
    it "blocks unused direct uploads #{authenticated ? 'after sign in' : 'for guests'} without creating blobs" do
      sign_in user if authenticated

      expect {
        post "/rails/active_storage/direct_uploads", params: {
          blob: { filename: "avatar.png", byte_size: 1, checksum: "ndTkYSaMgDT1yFZOFVxnpg==", content_type: "image/png" }
        }, as: :json
      }.not_to change(ActiveStorage::Blob, :count)

      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
      expect(user.reload.avatar).not_to be_attached
    end
  end

  it "requires sign in" do
    get account_settings_path
    expect(response).to redirect_to(new_user_session_path)

    patch account_settings_path, params: { user: { allows_new_followers: "0" } }
    expect(response).to redirect_to(new_user_session_path)
    expect(user.reload.allows_new_followers).to be(true)

    patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
    expect(response).to redirect_to(new_user_session_path)
    delete avatar_account_settings_path
    expect(response).to redirect_to(new_user_session_path)
    expect(user.reload.avatar).not_to be_attached
  end

  it "shows separate profile and interaction forms and an account withdrawal link" do
    sign_in user
    get account_settings_path

    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    profile_form = page.at_css("#profile-settings form[action='#{account_settings_path}']")
    interaction_form = page.at_css("#interaction-preferences form[action='#{account_settings_path}']")
    expect(profile_form).to be_present
    expect(interaction_form).to be_present
    expect(profile_form.at_css("input[name='user[name]'][value='Reader']")).to be_present
    %w[accepts_book_friend_requests accepts_group_invitations allows_new_followers].each do |field|
      expect(interaction_form.at_css("input[type='checkbox'][name='user[#{field}]']")).to be_present
      expect(profile_form.at_css("input[name='user[#{field}]']")).to be_nil
    end
    expect(interaction_form.at_css("input[name='user[name]']")).to be_nil
    expect(page.at_css("#account-management a[href='#{account_withdrawal_path}']")).to be_present
    expect(page.at_css("nav a[href='#{account_settings_path}']")).to be_nil
    expect(page.at_css("nav a[href='#{account_relationships_path}']")).to be_nil
    expect(page.at_css("nav a[href='#{user_path(user)}']")).to be_present
    expect(page.at_css("nav a[href='#{account_withdrawal_path}']")).to be_nil
  end

  it "updates the name without changing interaction preferences" do
    sign_in user

    patch account_settings_path, params: { user: { name: "Updated Reader" } }
    expect(response).to redirect_to(account_settings_path)
    expect(user.reload).to have_attributes(
      name: "Updated Reader",
      accepts_book_friend_requests: true,
      accepts_group_invitations: true,
      allows_new_followers: true
    )
  end

  it "keeps password changes available to the administrator and denies profile and avatar changes" do
    admin = User.create!(name: "Initial operator", email: "settings-operator@example.com", password: "password123!", global_admin: true)
    admin.avatar.attach(png_upload)
    sign_in admin

    get account_settings_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#password-settings form[action='#{password_account_settings_path}']")).to be_present
    expect(page.css("#profile-settings, #avatar-settings, #interaction-preferences, #account-management")).to be_empty
    expect(page.at_css("main a[href='#{user_path(admin)}']")).to be_present

    expect {
      patch account_settings_path, params: { user: { name: "Changed operator", allows_new_followers: "0" } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    }.not_to change { admin.reload.attributes.slice("name", "allows_new_followers") }

    expect {
      patch avatar_account_settings_path, params: { user: { avatar: png_upload(2) } }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
      delete avatar_account_settings_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("auth.alerts.not_authorized"))
    }.not_to change { admin.reload.avatar.blob_id }

    patch password_account_settings_path, params: {
      user: { current_password: "password123!", password: "changed-password123!", password_confirmation: "changed-password123!" }
    }
    expect(response).to redirect_to(new_user_session_path)
    expect(admin.reload.valid_password?("changed-password123!")).to be(true)
  end

  it "lets a legacy account set a handle once and keeps invalid input visible" do
    sign_in user

    patch account_settings_path, params: { user: { name: "Unsaved Reader", handle: "invalid-name" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("invalid-name")
    expect(response.body).to include("Unsaved Reader")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#profile-settings [role='alert']")).to be_present
    expect(page.css("#avatar-settings [role='alert']")).to be_empty
    expect(user.reload.handle).to be_nil
    expect(user.name).to eq("Reader")

    patch account_settings_path, params: { user: { name: "Reader", handle: "Reader_One" } }
    expect(response).to redirect_to(account_settings_path)
    expect(user.reload.handle).to eq("reader_one")

    patch account_settings_path, params: { user: { handle: "changed_name" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.reload.handle).to eq("reader_one")
  end

  it "shows handle guidance only while the account has no handle" do
    sign_in user

    get account_settings_path
    expect(response.body).to include(I18n.t("user_handle.guidance"))

    user.update!(handle: "reader_one")
    get account_settings_path
    expect(response.body).not_to include(I18n.t("user_handle.guidance"))
  end

  it "saves all three booleans, including unchecked checkboxes, then redirects back" do
    sign_in user
    user.update!(name: "Unchanged Reader")
    patch account_settings_path, params: {
      user: {
        accepts_book_friend_requests: "0",
        accepts_group_invitations: "0",
        allows_new_followers: "0"
      }
    }

    expect(response).to redirect_to(account_settings_path)
    expect(user.reload).to have_attributes(
      name: "Unchanged Reader",
      accepts_book_friend_requests: false,
      accepts_group_invitations: false,
      allows_new_followers: false
    )
  end

  it "does not update another user's settings through submitted attributes" do
    other = User.create!(name: "Other", email: "settings-other@example.com", password: "password123!")
    sign_in user

    patch account_settings_path, params: {
      user: { id: other.id, name: "Changed Reader", global_admin: true, teacher: true, allows_new_followers: "0" }
    }

    expect(user.reload).to have_attributes(name: "Changed Reader", allows_new_followers: false)
    expect(user.global_admin?).to be(false)
    expect(user).not_to be_teacher
    expect(other.reload).to have_attributes(name: "Other", allows_new_followers: true)
    expect(other).not_to be_teacher
  end

  it "does not let a qualified teacher revoke their own qualification through settings" do
    user.update!(teacher: true)
    sign_in user

    patch account_settings_path, params: { user: { name: "New Name", teacher: false } }

    expect(response).to redirect_to(account_settings_path)
    expect(user.reload).to have_attributes(name: "New Name", teacher: true)
  end

  it "keeps the existing account withdrawal confirmation page reachable from settings" do
    sign_in user

    get account_settings_path
    expect(response.body).to include("href=\"#{account_withdrawal_path}\"")

    get account_withdrawal_path
    expect(response).to have_http_status(:ok)
  end

  it "shows a missing upload error once, only on the avatar card, using the current locale" do
    sign_in user
    %i[ko en].each do |locale|
      I18n.with_locale(locale) do
        message = ApplicationController.helpers.user_validation_error_message(ActiveModel::Error.new(user, :avatar, :blank))
        patch avatar_account_settings_path, params: { user: { avatar: "" } }

        expect(response).to have_http_status(:unprocessable_content)
        page = Nokogiri::HTML(response.body)
        expect(page.css("#profile-settings [role='alert']")).to be_empty
        expect(page.css("#avatar-settings [role='alert']").map { |node| node.text.strip }).to eq([ message ])
        expect(page.text.scan(message).size).to eq(1)
        expect(user.reload.avatar).not_to be_attached
      end
    end
  end

  it "uploads an avatar and shows it in settings without changing the existing profile fields" do
    sign_in user

    patch avatar_account_settings_path, params: { user: { avatar: png_upload } }

    expect(response).to redirect_to(account_settings_path)
    expect(user.reload.avatar).to be_attached
    expect(user.name).to eq("Reader")

    get account_settings_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#avatar-settings img")["src"]).to eq(user_avatar_image_path(user, size: 128))
    expect(page.at_css("#avatar-settings input[type='file'][name='user[avatar]']")).to be_present

    patch account_settings_path, params: { user: { name: "Renamed reader" } }
    expect(response).to redirect_to(account_settings_path)
    expect(user.reload).to have_attributes(name: "Renamed reader")
    expect(user.avatar).to be_attached
  end

  it "replaces the uploaded image and removes the previous attachment" do
    sign_in user
    patch avatar_account_settings_path, params: { user: { avatar: png_upload(1) } }
    first_blob = user.reload.avatar.blob

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      patch avatar_account_settings_path, params: { user: { avatar: png_upload(2) } }
    end

    expect(response).to redirect_to(account_settings_path)
    expect(user.reload.avatar.blob_id).not_to eq(first_blob.id)
    expect(ActiveStorage::Attachment.where(blob_id: first_blob.id)).to be_empty
    expect(ActiveStorage::Blob.exists?(first_blob.id)).to be(false)
  end

  %i[withdrawal replacement removal].each do |change|
    it "withholds a processed avatar after #{change} during the request" do
      sign_in user
      patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
      expect(response).to redirect_to(account_settings_path)
      path = user_avatar_image_path(user, size: 128)
      viewer = User.create!(name: "Viewer", email: "avatar-revalidation-viewer@example.com", password: "password123!")
      sign_in viewer

      allow(ImageProcessingLock).to receive(:synchronize).and_wrap_original do |lock, &process|
        lock.call(&process).tap do
          case change
          when :withdrawal
            # Leave the attachment in place so the account state is the reason for denial.
            User.where(id: user.id).update_all(withdrawn_at: Time.current)
          when :replacement
            replacement = File.open(Rails.root.join("app/assets/images/avatars/user_profile_02_128.png")) do |file|
              ActiveStorage::Blob.create_and_upload!(io: file, filename: "replacement.png", content_type: "image/png")
            end
            expect(user.reload.save_validated_avatar(replacement)).to be(true)
          when :removal
            user.reload.avatar_attachment.destroy!
          end
        end
      end

      get path

      expect(response).to have_http_status(:not_found)
      expect(response.body).to be_empty
      expect(response.headers["Cache-Control"]).to include("private", "no-store")
    end
  end

  it "keeps the existing image when an SVG replacement is rejected" do
    sign_in user
    patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
    original_blob_id = user.reload.avatar.blob_id
    get account_settings_path
    original_src = Nokogiri::HTML(response.body).at_css("#avatar-settings img")["src"]

    Tempfile.create([ "invalid-avatar", ".svg" ]) do |file|
      file.binmode
      file.write('<svg xmlns="http://www.w3.org/2000/svg"></svg>')
      file.flush
      upload = Rack::Test::UploadedFile.new(file.path, "image/svg+xml")
      patch avatar_account_settings_path, params: { user: { avatar: upload } }
    end

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("activerecord.errors.models.user.attributes.avatar.invalid_format"))
    expect(user.reload.avatar.blob_id).to eq(original_blob_id)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#avatar-settings img")["src"]).to eq(original_src)
    expect(page.at_css("#avatar-settings [role='alert']")).to be_present
    expect(page.css("#profile-settings [role='alert']")).to be_empty
    expect(page.at_css("nav a[href='#{user_path(user)}'] img")["src"]).to eq(original_src)
  end

  it "keeps the existing image when storage rejects a replacement upload" do
    sign_in user
    patch avatar_account_settings_path, params: { user: { avatar: png_upload(1) } }
    original_blob_id = user.reload.avatar.blob_id
    original_attachment_id = user.avatar_attachment.id
    get account_settings_path
    original_src = Nokogiri::HTML(response.body).at_css("#avatar-settings img")["src"]
    allow_any_instance_of(ActiveStorage::Blob).to receive(:upload_without_unfurling).and_raise("storage unavailable")

    expect {
      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        patch avatar_account_settings_path, params: { user: { avatar: png_upload(2) } }
      end
    }.not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("settings.avatar.upload_failed"))
    expect(user.reload.avatar.blob_id).to eq(original_blob_id)
    expect(user.avatar_attachment.id).to eq(original_attachment_id)
    expect(ActiveStorage::Blob.exists?(original_blob_id)).to be(true)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#avatar-settings img")["src"]).to eq(original_src)
    expect(page.at_css("nav a[href='#{user_path(user)}'] img")["src"]).to eq(original_src)
  end

  it "rejects a damaged replacement before uploading and preserves both displayed avatars" do
    sign_in user
    patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
    original_blob_id = user.reload.avatar.blob_id
    get account_settings_path
    original_src = Nokogiri::HTML(response.body).at_css("#avatar-settings img")["src"]
    expect_any_instance_of(ActiveStorage::Blob).not_to receive(:upload_without_unfurling)

    expect {
      Tempfile.create([ "damaged-avatar", ".png" ]) do |file|
        file.binmode
        png = File.binread(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png"))
        file.write(png.byteslice(0, png.bytesize / 2))
        file.flush
        patch avatar_account_settings_path, params: { user: { avatar: Rack::Test::UploadedFile.new(file.path, "image/png") } }
      end
    }.not_to change(ActiveStorage::Blob, :count)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("activerecord.errors.models.user.attributes.avatar.invalid_format"))
    expect(user.reload.avatar.blob_id).to eq(original_blob_id)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#avatar-settings img")["src"]).to eq(original_src)
    expect(page.at_css("nav a[href='#{user_path(user)}'] img")["src"]).to eq(original_src)
  end

  it "rejects an oversized image without creating an attachment" do
    sign_in user
    Tempfile.create([ "large-avatar", ".png" ]) do |file|
      file.binmode
      file.write(File.binread(Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")))
      file.write("x" * (User::MAX_AVATAR_SIZE + 1))
      file.flush
      upload = Rack::Test::UploadedFile.new(file.path, "image/png")
      patch avatar_account_settings_path, params: { user: { avatar: upload } }
    end

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("activerecord.errors.models.user.attributes.avatar.too_large"))
    expect(user.reload.avatar).not_to be_attached
  end

  it "removes an uploaded image and returns to the assigned default avatar" do
    sign_in user
    patch avatar_account_settings_path, params: { user: { avatar: png_upload } }
    blob_id = user.reload.avatar.blob_id

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) do
      delete avatar_account_settings_path
    end

    expect(response).to redirect_to(account_settings_path)
    expect(response).to have_http_status(:see_other)
    expect(user.reload.avatar).not_to be_attached
    expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#avatar-settings img")["src"]).to include("user_profile_#{user.default_avatar_index.to_s.rjust(2, '0')}_128")
    expect(page.css("#profile-settings [role='alert'], #avatar-settings [role='alert']")).to be_empty
  end

  it "changes only the signed-in user's avatar even if another id is submitted" do
    other = User.create!(name: "Other", email: "other-avatar-settings@example.com", password: "password123!")
    sign_in user

    patch avatar_account_settings_path, params: { user: { id: other.id, avatar: png_upload } }

    expect(response).to redirect_to(account_settings_path)
    expect(user.reload.avatar).to be_attached
    expect(other.reload.avatar).not_to be_attached
  end
end
