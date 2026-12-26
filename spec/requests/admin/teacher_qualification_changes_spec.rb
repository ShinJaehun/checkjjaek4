require "rails_helper"

RSpec.describe "Admin teacher qualification changes", type: :request do
  let!(:admin) { User.create!(name: "Global Admin", email: "teacher-request-admin@example.com", password: "password123!", global_admin: true) }
  let!(:reader) { User.create!(name: "Reader", email: "teacher-request-reader@example.com", password: "password123!") }

  def submit_change(action, reason:, expected_change_id: nil)
    post admin_user_teacher_qualification_changes_path(reader), params: {
      teacher_qualification_change: { action:, reason: },
      expected_change_id:
    }
  end

  def change_qualification(action, expected_change_id: nil)
    Users::ChangeTeacherQualification.new(
      reader, actor: admin, action:, reason: "School assignment", expected_change_id:
    ).call!
  end

  it "uses the existing user detail and action page to grant, revoke and regrant qualification" do
    sign_in admin
    get admin_user_path(reader)
    page = Nokogiri::HTML(response.body)
    action_path = new_admin_user_teacher_qualification_change_path(reader)
    expect(page.at_css("#teacher_qualification h2").text).to eq("교사 등록 관리")
    expect(page.at_css("#teacher_qualification a[href='#{action_path}']").text).to eq("교사 등록")
    expect(page.at_css("a[href='#{new_admin_user_account_suspension_path(reader)}']")).to be_present
    status = page.at_css("#teacher_qualification [data-field='teacher-qualification']")
    expect(status.text).to include("등록 상태")
    expect(status.at_css(".rounded-full").text.strip).to eq("미등록")

    get action_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-account-action-context]").text).to include(reader.name, reader.email)
    expect(page.at_css("input[name='teacher_qualification_change[action]']")["value"]).to eq("grant")
    expect(page.text).to include(
      "이 회원을 교사로 등록하시겠습니까?",
      "교사로 등록하면 교실 개설을 신청하고 승인된 교실을 운영할 수 있습니다.",
      "메모 (선택)"
    )
    memo = page.at_css("textarea[name='teacher_qualification_change[reason]']")
    expect(memo).to be_present
    expect(memo["required"]).to be_nil
    expect(memo["placeholder"]).to eq("필요한 경우 참고 사항을 입력하세요.")

    expect {
      submit_change(:grant, reason: "School assignment")
    }.to change(TeacherQualificationChange, :count).by(1)
    expect(response).to redirect_to(admin_user_path(reader))
    expect(flash[:notice]).to eq("교사로 등록했습니다.")
    expect(reader.reload).to be_teacher
    grant = reader.teacher_qualification_changes.last
    expect(grant.reason).to eq("School assignment")
    expect(request.filtered_parameters.dig("teacher_qualification_change", "reason")).to eq("[FILTERED]")

    get admin_users_path, params: { role: "regular" }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#user_#{reader.id} [data-role='teacher']").text.strip).to eq("교사")
    expect(page.at_css("#admin_inventory_card_user_#{reader.id} [data-role='teacher']").text.strip).to eq("교사")
    expect(page.at_css("#user_#{reader.id} [data-role='regular']")).to be_present

    get action_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("input[name='teacher_qualification_change[action]']")["value"]).to eq("revoke")
    expect(page.at_css("input[name='expected_change_id']")["value"]).to eq(grant.id.to_s)
    expect(page.text).to include(
      "이 회원의 교사 등록을 해제하시겠습니까?",
      "등록을 해제해도 일반 회원 활동과 동아리 활동에는 영향을 주지 않습니다."
    )
    expect(page.at_css("textarea[name='teacher_qualification_change[reason]']")["required"]).to be_nil

    expect {
      submit_change(:revoke, reason: "Assignment ended", expected_change_id: grant.id)
    }.to change(TeacherQualificationChange, :count).by(1)
    expect(reader.reload).not_to be_teacher
    expect(flash[:notice]).to eq("교사 등록을 해제했습니다.")
    revoke = reader.teacher_qualification_changes.last

    submit_change(:grant, reason: "New assignment", expected_change_id: revoke.id)
    expect(reader.reload).to be_teacher

    get admin_user_path(reader)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#admin_user_identity [data-role='teacher']").text.strip).to eq("교사")
    expect(page.at_css("#teacher_qualification [data-field='teacher-qualification'] .rounded-full").text.strip).to eq("등록됨")
    expect(page.at_css("#teacher_qualification a[href='#{action_path}']").text).to eq("교사 등록 해제")
    expect(page.at_css("#teacher_qualification h3").text).to eq("교사 등록 이력")
    history = page.css("#teacher_qualification [data-teacher-qualification-action]")
    expect(history.map { |entry| entry["data-teacher-qualification-action"] }).to eq(%w[grant revoke grant])
    expect(history.first.at_css("p").element_children.map { |element| element.text.squish }).to eq(
      [ "교사 등록", "시스템 관리자", admin.name, "· #{I18n.l(reader.teacher_qualification_changes.last.created_at, format: :short)}" ]
    )
    expect(history.first.at_css("a[href='#{admin_user_path(admin)}']")).to be_present
    expect(history.first.at_css('[data-role-badge="global_admin"]').text).to eq("시스템 관리자")
    expect(history.first.at_css("[data-teacher-qualification-detail='memo']").text).to include("메모", "New assignment")
    expect(history.last.at_css("[data-teacher-qualification-detail='memo']").text).to include("School assignment")
    expect(page.at_css("#account_history").text).not_to include("School assignment")
    expect(page.at_css("a[href='#{new_admin_user_account_suspension_path(reader)}']")).to be_present
    expect(ModerationAction.where(target: reader)).to be_empty
  end

  it "blocks guests and ordinary users, including qualified teachers, from changing qualification" do
    path = new_admin_user_teacher_qualification_change_path(reader)
    get path
    expect(response).to redirect_to(new_user_session_path)
    submit_change(:grant, reason: "Unauthorized")
    expect(response).to redirect_to(new_user_session_path)

    teacher = User.create!(name: "Teacher", email: "teacher-ordinary@example.com", password: "password123!", teacher: true)
    sign_in teacher
    get path
    expect(response).to redirect_to(root_path)
    expect {
      submit_change(:grant, reason: "Unauthorized")
    }.not_to change(TeacherQualificationChange, :count)
    expect(response).to redirect_to(root_path)
    expect(reader.reload).not_to be_teacher

    change_qualification(:grant)
    grant = reader.teacher_qualification_changes.last
    expect {
      submit_change(:revoke, reason: "Unauthorized", expected_change_id: grant.id)
    }.not_to change(TeacherQualificationChange, :count)
    expect(response).to redirect_to(root_path)
    expect(reader.reload).to be_teacher
  end

  %i[suspended_at withdrawn_at].each do |restricted_at|
    it "blocks new registration, including a previously opened form, when #{restricted_at} is set" do
      sign_in admin
      path = new_admin_user_teacher_qualification_change_path(reader)
      get path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("input[name='teacher_qualification_change[action]']")["value"]).to eq("grant")

      reader.update!(restricted_at => Time.current)

      expect {
        submit_change(:grant, reason: nil)
      }.not_to change(TeacherQualificationChange, :count)
      expect(response).to redirect_to(root_path)
      expect(reader.reload).not_to be_teacher

      get admin_user_path(reader)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#teacher_qualification a[href='#{path}']")).to be_nil
      get path
      expect(response).to redirect_to(root_path)
    end

    it "allows registration removal but rejects re-registration when #{restricted_at} is set" do
      change_qualification(:grant)
      grant = reader.teacher_qualification_changes.sole
      reader.update!(restricted_at => Time.current)
      expect(reader.reload).to be_teacher
      expect(reader.teacher_qualification_changes).to contain_exactly(grant)

      sign_in admin
      path = new_admin_user_teacher_qualification_change_path(reader)
      get admin_user_path(reader)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("#teacher_qualification a[href='#{path}']").text).to eq("교사 등록 해제")
      get path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("input[name='teacher_qualification_change[action]']")["value"]).to eq("revoke")

      expect {
        submit_change(:grant, reason: nil, expected_change_id: grant.id)
      }.not_to change(TeacherQualificationChange, :count)
      expect(response).to redirect_to(admin_user_path(reader))
      expect(reader.reload).to be_teacher

      expect {
        submit_change(:revoke, reason: nil, expected_change_id: grant.id)
      }.to change(TeacherQualificationChange, :count).by(1)
      expect(response).to redirect_to(admin_user_path(reader))
      expect(reader.reload).not_to be_teacher
      expect(reader.public_send(restricted_at)).to be_present
      revoke = reader.teacher_qualification_changes.last
      expect(revoke).to have_attributes(user: reader, actor: admin, action: "revoke", reason: nil)

      get admin_user_path(reader)
      expect(Nokogiri::HTML(response.body).at_css("#teacher_qualification a[href='#{path}']")).to be_nil
      get path
      expect(response).to redirect_to(root_path)
      expect {
        submit_change(:grant, reason: "Re-registration", expected_change_id: revoke.id)
      }.not_to change(TeacherQualificationChange, :count)
      expect(response).to redirect_to(root_path)
      expect(reader.reload).not_to be_teacher
      expect(reader.teacher_qualification_changes).to contain_exactly(grant, revoke)
    end
  end

  it "accepts an omitted memo and whitespace-only memo and omits empty memo boxes" do
    sign_in admin
    expect {
      post admin_user_teacher_qualification_changes_path(reader), params: {
        teacher_qualification_change: { action: "grant" }
      }
    }.to change(TeacherQualificationChange, :count).by(1)
    expect(response).to redirect_to(admin_user_path(reader))
    grant = reader.teacher_qualification_changes.last
    expect(reader.reload).to be_teacher
    expect(grant).to have_attributes(user: reader, actor: admin, action: "grant", reason: nil)
    expect(grant.created_at).to be_present

    expect {
      post admin_user_teacher_qualification_changes_path(reader), params: {
        teacher_qualification_change: { action: "revoke", reason: " \t\n " },
        expected_change_id: grant.id
      }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    }.to change(TeacherQualificationChange, :count).by(1)
    expect(response).to redirect_to(admin_user_path(reader))
    revoke = reader.teacher_qualification_changes.last
    expect(reader.reload).not_to be_teacher
    expect(revoke).to have_attributes(user: reader, actor: admin, action: "revoke", reason: nil)
    expect(revoke.created_at).to be_present

    get admin_user_path(reader)
    history = Nokogiri::HTML(response.body).css("#teacher_qualification [data-teacher-qualification-action]")
    expect(history.map { |entry| entry["data-teacher-qualification-action"] }).to eq(%w[revoke grant])
    expect(history.css("[data-teacher-qualification-detail='memo']")).to be_empty
    expect(history.map(&:text)).to all(include("시스템 관리자", admin.name))
  end

  it "displays a previously saved reason as a memo with the authority badge after the actor loses admin access" do
    former_admin = User.create!(name: "Former admin", email: "teacher-former-admin@example.com", password: "password123!", global_admin: true)
    Users::ChangeTeacherQualification.new(
      reader, actor: former_admin, action: :grant, reason: "Original reason", expected_change_id: nil
    ).call!
    grant = reader.teacher_qualification_changes.sole
    former_admin.update!(global_admin: false)

    sign_in admin
    get admin_user_path(reader)
    entry = Nokogiri::HTML(response.body).at_css("#teacher_qualification [data-teacher-qualification-action='grant']")
    expect(entry.at_css('[data-role-badge="global_admin"]').text).to eq("시스템 관리자")
    expect(entry.at_css("a[href='#{admin_user_path(former_admin)}']").text).to eq(former_admin.name)
    expect(entry.at_css("[data-teacher-qualification-detail='memo']").text).to include("메모", "Original reason")
    expect(grant.reload).to have_attributes(actor: former_admin, reason: "Original reason")
  end

  it "preserves the action form and entered memo on HTML and Turbo audit persistence failures" do
    sign_in admin
    allow(TeacherQualificationChange).to receive(:create!).and_raise(
      ActiveRecord::RecordInvalid.new(TeacherQualificationChange.new)
    )
    [ "text/html", "text/vnd.turbo-stream.html" ].each do |accept|
      expect {
        post admin_user_teacher_qualification_changes_path(reader), params: {
          teacher_qualification_change: { action: "grant", reason: "Retry memo" }
        }, headers: { "Accept" => accept }
      }.not_to change(TeacherQualificationChange, :count)

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[role='alert']").text).to include(I18n.t("admin.users.teacher_qualification.failed"))
      expect(page.at_css("input[name='teacher_qualification_change[action]']")["value"]).to eq("grant")
      expect(page.at_css("textarea[name='teacher_qualification_change[reason]']").text.strip).to eq("Retry memo")
      expect(reader.reload).not_to be_teacher
    end
  end

  it "rejects a stale form after the qualification has changed and returned to the previous state" do
    sign_in admin
    get new_admin_user_teacher_qualification_change_path(reader)
    change_qualification(:grant)
    change_qualification(:revoke, expected_change_id: reader.teacher_qualification_changes.last.id)

    expect {
      submit_change(:grant, reason: "Stale assignment")
    }.not_to change(TeacherQualificationChange, :count)

    expect(response).to redirect_to(admin_user_path(reader))
    expect(flash[:alert]).to eq(I18n.t("admin.users.teacher_qualification.stale_change"))
    expect(reader.reload).not_to be_teacher
  end

  it "keeps ordinary SNS permissions in an existing session after qualification changes" do
    sign_in reader
    change_qualification(:grant)

    get admin_users_path
    expect(response).to redirect_to(root_path)
    expect {
      post jjaeks_path, params: { jjaek: { content: "Reading as a teacher" } }
    }.to change { reader.jjaeks.count }.by(1)

    change_qualification(:revoke, expected_change_id: reader.teacher_qualification_changes.last.id)
    expect {
      post jjaeks_path, params: { jjaek: { content: "Reading as a regular user" } }
    }.to change { reader.jjaeks.count }.by(1)
    get account_settings_path
    expect(response).to have_http_status(:ok)
  end

  it "keeps account suspension and restoration independent of teacher qualification" do
    change_qualification(:grant)
    sign_in reader
    Users::SuspendAccount.new(reader, actor: admin, public_reason: "other").call!
    suspension = reader.current_suspension_action
    expect(reader.reload).to be_teacher

    expect {
      post jjaeks_path, params: { jjaek: { content: "Blocked teacher mutation" } }
    }.not_to change(Jjaek, :count)
    expect(response).to redirect_to(new_user_session_path)

    post user_session_path, params: { user: { email: reader.email, password: "password123!" } }
    expect(response).to have_http_status(:unprocessable_content)

    sign_in admin
    submit_change(:revoke, reason: "Assignment ended", expected_change_id: reader.teacher_qualification_changes.last.id)
    expect(reader.reload).to be_suspended
    expect(reader).not_to be_teacher
    revoke = reader.teacher_qualification_changes.last
    expect {
      submit_change(:grant, reason: "New assignment", expected_change_id: revoke.id)
    }.not_to change(TeacherQualificationChange, :count)
    expect(response).to redirect_to(root_path)
    expect(reader.reload).to be_suspended
    expect(reader).not_to be_teacher
    expect(reader.current_suspension_action).to eq(suspension)

    get admin_user_path(reader)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{new_admin_user_account_restoration_path(reader)}']")).to be_present
    Users::RestoreAccount.new(reader, actor: admin, public_reason: "Restored", expected_action_id: suspension.id).call!
    expect(reader.reload).not_to be_suspended
    expect(reader).not_to be_teacher

    expect {
      submit_change(:grant, reason: "New assignment", expected_change_id: revoke.id)
    }.to change(TeacherQualificationChange, :count).by(1)
    expect(response).to redirect_to(admin_user_path(reader))
    expect(reader.reload).not_to be_suspended
    expect(reader).to be_teacher
  end
end
