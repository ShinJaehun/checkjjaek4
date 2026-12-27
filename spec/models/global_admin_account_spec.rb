require "rails_helper"

RSpec.describe User, "system administrator account" do
  let!(:admin) { User.create!(name: "Operations", email: "initial-admin@example.com", password: "password123!", global_admin: true) }

  it "creates the first administrator and rejects another at both persistence boundaries" do
    expect(admin.reload).to be_global_admin
    duplicate = User.new(name: "Duplicate", email: "second-admin@example.com", password: "password123!", global_admin: true)
    expect(duplicate).not_to be_valid
    expect(duplicate.errors.of_kind?(:global_admin, :taken)).to be(true)

    expect {
      User.transaction(requires_new: true) do
        User.insert_all!([ { name: duplicate.name, email: duplicate.email, global_admin: true } ])
      end
    }.to raise_error(ActiveRecord::RecordNotUnique, /index_users_on_single_global_admin/)
    expect(User.where(global_admin: true)).to contain_exactly(admin)
  end

  it "rejects promotion even on an ordinary account when no administrator exists" do
    # Simulate an unprovisioned database.
    admin.update_column(:global_admin, false)

    expect(admin.update(global_admin: true)).to be(false)
    expect(admin.errors.of_kind?(:global_admin, :invalid)).to be(true)
    expect(admin.reload).not_to be_global_admin
  end

  it "protects the administrator from role changes, suspension, withdrawal and deletion" do
    { global_admin: false, suspended_at: Time.current, withdrawn_at: Time.current, teacher: true }.each do |attribute, value|
      expect(admin.update(attribute => value)).to be(false)
      expect(admin.errors.of_kind?(attribute, :invalid)).to be(true)
      admin.reload
    end

    expect { admin.destroy! }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect(admin.reload).to be_global_admin
    expect(admin).to be_active_for_authentication
  end

  it "can recover its password through Devise" do
    token = admin.send_reset_password_instructions
    recovered = User.reset_password_by_token(
      reset_password_token: token, password: "new-password123!", password_confirmation: "new-password123!"
    )

    expect(recovered.errors).to be_empty
    expect(admin.reload.valid_password?("new-password123!")).to be(true)
    expect(admin).to be_global_admin
  end
end
