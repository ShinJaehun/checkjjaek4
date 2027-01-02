require "rails_helper"

RSpec.describe GroupPolicy do
  let(:group_admin) { User.create!(name: "Group admin", email: "group-policy-group_admin@example.com", password: "password123!", password_confirmation: "password123!") }
  let(:viewer) { User.create!(name: "Viewer", email: "group-policy-viewer@example.com", password: "password123!", password_confirmation: "password123!") }

  %i[rejected cancelled].each do |status|
    it "limits #{status} results to their applicant and global admin without operational permissions" do
      admin = User.create!(name: "Reviewer", email: "terminal-policy-admin@example.com", password: "password123!", global_admin: true)
      group = Group.create!(group_admin:, name: "Application", application_purpose: "Read together")
      group.group_memberships.create!(user: viewer, status: :active)
      group.update!(lifecycle_status: status)

      expect(described_class.new(group_admin, group).show?).to be(true)
      expect(described_class.new(admin, group).show?).to be(true)
      expect(described_class.new(viewer, group).show?).to be(false)
      expect(described_class::Scope.new(viewer, Group).resolve).not_to include(group)
      expect(described_class::MembershipScope.new(group_admin, Group).resolve).not_to include(group)
      expect(described_class::CreateJjaekScope.new(group_admin, Group).resolve).not_to include(group)
      [ group_admin, viewer, admin ].each do |actor|
        policy = described_class.new(actor, group)
        %i[update? approve? reject? cancel_application? withdraw_reactivation? read_jjaeks? create_jjaek? close? request_reactivation? transfer_admin?].each do |permission|
          expect(policy.public_send(permission)).to be(false), "#{actor.name} should not have #{permission} on #{status}"
        end
      end
    end
  end

  describe "reactivation decisions" do
    it "allows only a global admin to reject and only the current group admin to withdraw" do
      admin = User.create!(name: "Reviewer", email: "reactivation-policy@example.com", password: "password123!", global_admin: true)
      group = Group.create!(group_admin:, name: "Returning", lifecycle_status: :active)
      group.group_memberships.create!(user: viewer, status: :active)
      group.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
      group.update!(lifecycle_status: :pending_approval)

      expect(described_class.new(admin, group).reject?).to be(true)
      expect(described_class.new(group_admin, group).withdraw_reactivation?).to be(true)
      [ group_admin, viewer, nil ].each do |actor|
        expect(described_class.new(actor, group).reject?).to be(false)
      end
      [ admin, viewer, nil ].each do |actor|
        expect(described_class.new(actor, group).withdraw_reactivation?).to be(false)
      end
      expect(described_class.new(group_admin, group).cancel_application?).to be(false)

      group.update!(group_admin: viewer)
      expect(described_class.new(group_admin, group).withdraw_reactivation?).to be(false)
      expect(described_class.new(viewer, group).withdraw_reactivation?).to be(true)
      group.update!(lifecycle_status: :inactive)
      expect(described_class.new(admin, group).reject?).to be(false)
      expect(described_class.new(viewer, group).withdraw_reactivation?).to be(false)
    end

    it "does not permit withdrawing an initial application or an approved reactivation" do
      group = Group.create!(group_admin:, name: "Initial", application_purpose: "Read")
      expect(described_class.new(group_admin, group).withdraw_reactivation?).to be(false)
      expect(described_class.new(group_admin, group).cancel_application?).to be(true)
      group.update!(lifecycle_status: :active)
      group.update!(lifecycle_status: :inactive, closed_at: Time.current, closure_reason: "Finished")
      group.update!(lifecycle_status: :pending_approval)
      group.update!(lifecycle_status: :active)
      expect(described_class.new(group_admin, group).withdraw_reactivation?).to be(false)
    end
  end

  it "limits admin inventory scope to global admins" do
    admin = User.create!(name: "Admin", email: "inventory-policy-admin@example.com", password: "password123!", global_admin: true)
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private inventory", group_type: :private_group)

    expect(described_class::AdminInventoryScope.new(admin, Group.all).resolve).to include(group)
    expect(described_class::AdminInventoryScope.new(viewer, Group.all).resolve).to be_empty
  end

  describe "#show?" do
    it "allows signed-in users to view public and approval groups" do
      public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)

      expect(described_class.new(viewer, public_group).show?).to be(true)
      expect(described_class.new(viewer, approval_group).show?).to be(true)
    end

    it "allows only active members to view a private group" do
      private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)

      expect(described_class.new(viewer, private_group).show?).to be(false)

      private_group.group_memberships.create!(user: viewer, status: :active)
      active_policy = described_class.new(viewer, private_group)
      expect(active_policy.show?).to be(true)
      expect(active_policy.read_jjaeks?).to be(true)
      expect(active_policy.create_jjaek?).to be(true)

      private_group.group_memberships.find_by!(user: viewer).destroy!
      policy = described_class.new(viewer, private_group)
      expect(policy.show?).to be(false)
      expect(policy.read_jjaeks?).to be(false)
      expect(policy.create_jjaek?).to be(false)
    end

    it "does not treat an invitation as private group access" do
      private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Invited", group_type: :private_group)
      private_group.group_memberships.create!(user: viewer, status: :invited)

      policy = described_class.new(viewer, private_group)
      expect(policy.show?).to be(false)
      expect(policy.read_jjaeks?).to be(false)
    end
  end

  describe "lifecycle access" do
    it "shows pending groups only to their group_admin" do
      group = Group.create!(group_admin: group_admin, name: "Pending", group_type: :public_group, application_purpose: "Read together")

      expect(described_class.new(group_admin, group).show?).to be(true)
      expect(described_class.new(viewer, group).show?).to be(false)
      expect(described_class.new(group_admin, group).read_jjaeks?).to be(false)
    end

    it "lets active members read an inactive group without exposing it to nonmembers" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Closed", group_type: :public_group)
      group.group_memberships.create!(user: viewer, status: :active)
      group.update!(
        lifecycle_status: :inactive,
        closure_reason: "Test closure",
        closed_at: Time.current
      )
      nonmember = User.create!(name: "Nonmember", email: "closed-group-nonmember@example.com", password: "password123!", password_confirmation: "password123!")

      expect(described_class.new(viewer, group).show?).to be(true)
      expect(described_class.new(viewer, group).read_jjaeks?).to be(true)
      expect(described_class.new(viewer, group).create_jjaek?).to be(false)
      expect(described_class.new(nonmember, group).show?).to be(false)
    end
  end

  describe described_class::Scope do
    it "includes discoverable groups and active private group memberships" do
      public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
      approval_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Approval", group_type: :approval_group)
      joined_private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Joined private", group_type: :private_group)
      hidden_private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Hidden private", group_type: :private_group)
      invited_private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Invited private", group_type: :private_group)
      joined_private_group.group_memberships.create!(user: viewer, status: :active)
      invited_private_group.group_memberships.create!(user: viewer, status: :invited)

      resolved = described_class.new(viewer, Group.all).resolve

      expect(resolved).to include(public_group, approval_group, joined_private_group)
      expect(resolved).not_to include(hidden_private_group, invited_private_group)
    end

    it "keeps pending and inactive groups out of general discovery" do
      pending = Group.create!(group_admin: group_admin, name: "Pending", group_type: :public_group, application_purpose: "Read together")
      inactive = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Inactive", group_type: :public_group)
      inactive.update!(
        lifecycle_status: :inactive,
        closure_reason: "Test closure",
        closed_at: Time.current
      )
      expect(described_class.new(viewer, Group.all).resolve).not_to include(pending, inactive)
      expect(described_class.new(group_admin, Group.all).resolve).to include(pending, inactive)
    end
  end

  it "allows a signed-in user to create a private group" do
    private_group = Group.new(group_admin: viewer, name: "Private", group_type: :private_group)

    expect(described_class.new(viewer, private_group).create?).to be(true)
  end

  describe "#edit? and #update?" do
    it "allows only the group_admin" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Managed", group_type: :public_group)
      group.group_memberships.create!(user: viewer, status: :active)
      nonmember = User.create!(name: "Nonmember", email: "group-policy-nonmember@example.com", password: "password123!", password_confirmation: "password123!")

      expect(described_class.new(group_admin, group).edit?).to be(true)
      expect(described_class.new(group_admin, group).update?).to be(true)
      expect(described_class.new(viewer, group).update?).to be(false)
      expect(described_class.new(nonmember, group).edit?).to be(false)
    end
  end

  describe "operation suspension" do
    it "allows only global admins and blocks group mutations while suspended" do
      group = Group.create!(lifecycle_status: :active, group_admin:, name: "Moderated", group_type: :public_group)
      admin = User.create!(name: "Admin", email: "operation-policy-admin@example.com", password: "password123!", global_admin: true)

      expect(described_class.new(admin, group).suspend_operation?).to be(true)
      expect(described_class.new(group_admin, group).suspend_operation?).to be(false)
      group.update!(operation_suspended_at: Time.current)

      owner_policy = described_class.new(group_admin, group)
      expect(owner_policy).not_to be_update
      expect(owner_policy).not_to be_close
      expect(owner_policy).not_to be_transfer_admin
      expect(described_class.new(admin, group).restore_operation?).to be(true)
      expect(described_class.new(group_admin, group).restore_operation?).to be(false)
    end
  end

  describe "#view_members?" do
    it "allows only the group admin and global admin" do
      group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Members", group_type: :public_group)
      admin = User.create!(name: "Global admin", email: "member-policy-admin@example.com", password: "password123!", global_admin: true)

      expect(described_class.new(group_admin, group).view_members?).to be(true)
      expect(described_class.new(admin, group).view_members?).to be(true)
      expect(described_class.new(viewer, group).view_members?).to be(false)
    end
  end

  describe "#view_content_inventory?" do
    let(:group) { Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Content inventory", group_type: :private_group) }

    it "allows the current group admin in active and inactive groups, including operation suspension" do
      expect(described_class.new(group_admin, group).view_content_inventory?).to be(true)

      group.update!(operation_suspended_at: Time.current)
      expect(described_class.new(group_admin, group).view_content_inventory?).to be(true)

      group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
      expect(described_class.new(group_admin, group).view_content_inventory?).to be(true)
    end

    it "rejects a pending group's admin" do
      pending = Group.create!(group_admin: group_admin, name: "Pending content", group_type: :private_group, application_purpose: "Read together")

      expect(described_class.new(group_admin, pending).view_content_inventory?).to be(false)

      pending.update!(operation_suspended_at: Time.current)
      expect(described_class.new(group_admin, pending).view_content_inventory?).to be(false)
    end

    it "rejects members, other group admins, global admins without the group relationship, and guests" do
      group.group_memberships.create!(user: viewer, status: :active)
      other_admin = User.create!(name: "Other admin", email: "content-policy-other-admin@example.com", password: "password123!")
      Group.create!(lifecycle_status: :active, group_admin: other_admin, name: "Other group", group_type: :public_group)
      global_admin = User.create!(name: "Global admin", email: "content-policy-global-admin@example.com", password: "password123!", global_admin: true)

      [ viewer, other_admin, global_admin, nil ].each do |actor|
        expect(described_class.new(actor, group).view_content_inventory?).to be(false)
      end
    end

    it "denies the member inventory even with legacy system admin ownership" do
      global_admin = User.create!(name: "Global admin", email: "content-policy-global-owner@example.com", password: "password123!", global_admin: true)
      owned_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Globally owned", group_type: :private_group)

      owned_group.update_column(:group_admin_id, global_admin.id)

      expect(described_class.new(global_admin, owned_group).view_content_inventory?).to be(false)
    end
  end

  describe "#transfer_admin?" do
    it "reserves immediate transfer for global admins and allows internal requests only in active groups" do
      admin = User.create!(name: "Global admin", email: "transfer-policy-admin@example.com", password: "password123!", password_confirmation: "password123!", global_admin: true)
      active = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Active", group_type: :public_group)
      inactive = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Inactive", group_type: :public_group)
      inactive.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)
      pending = Group.create!(group_admin: group_admin, name: "Pending", group_type: :public_group, application_purpose: "Read together")
      active.group_memberships.create!(user: viewer, status: :active)

      expect(described_class.new(group_admin, active).transfer_admin?).to be(false)
      expect(described_class.new(group_admin, inactive).transfer_admin?).to be(false)
      expect(described_class.new(group_admin, pending).transfer_admin?).to be(false)
      expect(described_class.new(viewer, active).transfer_admin?).to be(false)
      expect(described_class.new(admin, active).transfer_admin?).to be(true)
      expect(described_class.new(admin, inactive).transfer_admin?).to be(true)
      expect(described_class.new(admin, pending).transfer_admin?).to be(false)
      expect(described_class.new(group_admin, active).request_admin_transfer?).to be(true)
      expect(described_class.new(group_admin, inactive).request_admin_transfer?).to be(false)
      expect(described_class.new(group_admin, pending).request_admin_transfer?).to be(false)
      expect(described_class.new(viewer, active).request_admin_transfer?).to be(false)
      expect(described_class.new(admin, active).request_admin_transfer?).to be(false)
    end
  end

  it "gives a global admin operational investigation without general group lifecycle actions" do
    admin = User.create!(name: "Admin", email: "policy-global-admin@example.com", password: "password123!", password_confirmation: "password123!", global_admin: true)
    group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Group admin managed", group_type: :private_group)
    policy = described_class.new(admin, group)

    expect(policy.view_admin_details?).to be(true)
    expect(policy.view_admin_inventory?).to be(true)
    expect(policy.edit?).to be(false)
    expect(policy.update?).to be(false)
    expect(policy.close?).to be(false)
    expect(policy.request_reactivation?).to be(false)
    expect(policy.show?).to be(true)
    expect(policy.read_jjaeks?).to be(true)
    expect(policy.create_jjaek?).to be(false)
  end

  it "includes every group in the general scope for a global admin" do
    admin = User.create!(name: "Admin", email: "policy-scope-admin@example.com", password: "password123!", global_admin: true)
    public_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Public", group_type: :public_group)
    private_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Private", group_type: :private_group)
    pending_group = Group.create!(group_admin: group_admin, name: "Pending", group_type: :approval_group, application_purpose: "Read together")
    inactive_group = Group.create!(lifecycle_status: :active, group_admin: group_admin, name: "Inactive", group_type: :private_group)
    inactive_group.update!(lifecycle_status: :inactive, closure_reason: "Finished", closed_at: Time.current)

    resolved = described_class::Scope.new(admin, Group.all).resolve

    expect(resolved).to include(public_group, private_group, pending_group, inactive_group)
  end
end
