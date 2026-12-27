require "rails_helper"

RSpec.describe GlobalAdminRoleChange do
  it "retains historical transition data and its User reference without a write path" do
    user = User.create!(name: "Historic target", email: "historic-role@example.com", password: "password123!")
    attributes = {
      user_id: user.id, action: :grant, global_admin_before: false, global_admin_after: true,
      reason: "Original reason", operator_uid: 1000, operator_account: "deploy",
      server_hostname: "app-server", execution_id: SecureRandom.uuid
    }
    # Load an audit row that predates removal of the role change feature.
    described_class.insert_all!([ attributes ])
    record = described_class.find_by!(execution_id: attributes[:execution_id])

    expect(record).to have_attributes(
      user:, action: "grant", global_admin_before: false, global_admin_after: true,
      reason: "Original reason", operator_uid: 1000, operator_account: "deploy", server_hostname: "app-server"
    )
    expect { described_class.create!(attributes.merge(execution_id: SecureRandom.uuid)) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { record.update!(reason: "Replacement") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { record.update_columns(reason: "Replacement") }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { record.destroy! }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { record.delete }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect(record.reload.reason).to eq("Original reason")
  end
end
