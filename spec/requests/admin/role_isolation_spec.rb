require "rails_helper"

RSpec.describe "System administrator role isolation" do
  let(:admin) { User.create!(name: "Operations", email: "role-isolation-admin@example.com", password: "password123!", global_admin: true) }
  let(:owner) { User.create!(name: "Teacher and owner", email: "role-isolation-owner@example.com", password: "password123!", teacher: true) }
  let(:reader) { User.create!(name: "Reader", email: "role-isolation-reader@example.com", password: "password123!") }

  def group_with(type)
    Group.create!(name: "Readers", group_admin: owner, group_type: type, lifecycle_status: :active)
  end

  it "blocks the administrator's account withdrawal without signing out" do
    sign_in admin

    delete account_withdrawal_path, params: { account_withdrawal: { current_password: "password123!" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(admin.reload).not_to be_withdrawn
    expect(admin).to be_global_admin

    get admin_users_path
    expect(response).to have_http_status(:ok)
  end

  it "denies joining public and approval groups and accepting a legacy invitation" do
    public_group = group_with(:public_group)
    approval_group = group_with(:approval_group)
    private_group = group_with(:private_group)
    invitation = private_group.group_memberships.create!(user: reader, status: :invited)
    invitation.update_column(:user_id, admin.id)
    application = approval_group.group_memberships.create!(user: reader, status: :pending)
    application.update_column(:user_id, admin.id)
    sign_in admin

    expect {
      [ public_group, approval_group ].each do |group|
        post group_group_memberships_path(group)
        expect(response).to redirect_to(root_path)
      end
      patch accept_group_group_membership_path(private_group, invitation)
      expect(response).to redirect_to(root_path)
    }.not_to change(GroupMembershipEvent, :count)
    expect(admin.group_memberships).to contain_exactly(invitation, application)
    expect(invitation.reload).to be_invited

    sign_in owner
    expect {
      patch group_group_membership_path(approval_group, application)
    }.not_to change(GroupMembershipEvent, :count)
    expect(application.reload).to be_pending
  end

  it "excludes invitations and transfer targets while preserving the platform transfer action" do
    group = group_with(:private_group)
    sign_in owner
    expect {
      post invite_group_group_memberships_path(group), params: { user_id: admin.id }
    }.not_to change(GroupMembership, :count)

    legacy_membership = group.group_memberships.create!(user: reader, status: :active)
    legacy_membership.update_column(:user_id, admin.id)
    group.group_memberships.create!(user: reader, status: :active)

    get new_group_admin_transfer_request_path(group)
    candidates = Nokogiri::HTML(response.body).css("[data-admin-transfer-candidate]")
    expect(candidates.map { |candidate| candidate.at_css("a[href*='target_id']")["href"] }).to eq(
      [ confirm_group_admin_transfer_requests_path(group, target_id: reader.id) ]
    )
    expect {
      post group_admin_transfer_requests_path(group), params: { target_id: admin.id, expected_admin_id: owner.id,
        expected_admin_transfer_version: group.admin_transfer_version }
    }.not_to change(GroupAdminTransferRequest, :count)
    expect(response).to redirect_to(new_group_admin_transfer_request_path(group))
    expect(group.reload.group_admin).to eq(owner)

    sign_in admin
    post group_admin_transfers_path(group), params: { new_admin_id: reader.id }
    expect(response).to redirect_to(admin_group_path(group))
    expect(group.reload.group_admin).to eq(reader)
    expect(group.group_membership_events.admin_role_granted.sole).to have_attributes(actor: admin, user: reader)
  end

  it "allows public classroom investigation and student administration while blocking teacher participation" do
    sign_in admin
    expect {
      post admin_user_teacher_qualification_changes_path(admin),
           params: { teacher_qualification_change: { action: "grant" } }
    }.not_to change(TeacherQualificationChange, :count)
    expect(response).to redirect_to(root_path)
    expect(admin.reload).not_to be_teacher

    classroom = Classroom.create!(teacher: owner, name: "Classroom", lifecycle_status: :active, approved_at: Time.current)
    student = classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
    public_post = classroom.classroom_jjaeks.create!(student:, content: "Public classroom discussion")
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: owner, content: "Private classroom question")
    # Simulate prior ownership retained by the migration.
    admin.update_column(:teacher, true)
    classroom.update_column(:teacher_id, admin.id)
    expect {
      post classrooms_path, params: { classroom: { name: "New classroom" } }
    }.not_to change(Classroom, :count)
    expect(response).to redirect_to(root_path)
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    feed = Nokogiri::HTML(response.body)
    expect(feed.at_css("#classroom_jjaek_#{public_post.id}").text).to include(public_post.content)
    expect(feed.at_css("form[action='#{classroom_jjaeks_path(classroom)}']")).to be_nil
    expect(response.body).not_to include(private_post.content)

    get classroom_jjaek_path(classroom, private_post)
    expect(response).to have_http_status(:not_found)
    expect {
      post classroom_jjaeks_path(classroom), params: { classroom_jjaek: { content: "Administrator participation" } }
    }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:forbidden)

    get classroom_students_path(classroom)
    expect(response).to have_http_status(:ok)
    expect(StudentManagementEvent.where(classroom:, actor: admin, event_type: "roster_viewed")).to exist
  end
end
