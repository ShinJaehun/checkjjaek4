require "rails_helper"

RSpec.describe "Moderation restoration action IDs", type: :request do
  let(:admin) { User.create!(name: "Platform admin", email: "restore-platform@example.com", password: "password123!", global_admin: true) }
  let(:group_admin) { User.create!(name: "Club admin", email: "restore-club@example.com", password: "password123!") }
  let(:member) { User.create!(name: "Member", email: "restore-member@example.com", password: "password123!") }
  let(:group) { Group.create!(group_admin:, name: "Readers", lifecycle_status: :active, group_type: :public_group) }
  let(:jjaek) { member.jjaeks.create!(group:, content: "Discussion") }
  let(:comment) { jjaek.comments.create!(user: member, content: "Reply") }
  let(:actor) { admin }
  let(:restoration_params) { { moderation_action: { public_reason: "Reviewed", internal_note: "Review note" } } }

  def apply_sanction
    sanction_service.new(target, actor:, public_reason: "other").call!
    current_sanction
  end

  def current_sanction
    target.reload.public_send(current_action)
  end

  def submitted_action_id
    Nokogiri::HTML(response.body).at_css("form input[type='hidden'][name='expected_action_id']")&.attr("value")
  end

  def restoration_state
    [ target.reload.attributes, ModerationAction.where(target:).order(:id).map(&:attributes), Notification.count ]
  end

  shared_examples "a restoration tied to the reviewed sanction" do
    it "restores the reviewed sanction and rejects its old form after a new sanction" do
      first_sanction = apply_sanction
      sign_in actor
      get new_path
      expect(response).to have_http_status(:ok)
      old_id = submitted_action_id
      expect(old_id).to eq(first_sanction.id.to_s)

      post create_path, params: restoration_params.merge(expected_action_id: old_id)
      expect(response).to have_http_status(:redirect)
      expect(current_sanction).to be_nil
      expect(ModerationAction.find_by!(reversal_of: first_sanction)).to have_attributes(actor:, public_reason: "Reviewed")

      second_sanction = apply_sanction
      expect(second_sanction.id).not_to eq(first_sanction.id)
      expect(Notifications::ModerationNotifier).not_to receive(:schedule)
      expect {
        post create_path, params: restoration_params.merge(expected_action_id: old_id)
      }.not_to change { restoration_state }

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      message = "제재 상태가 변경되었습니다. 현재 조치를 다시 확인해 주세요."
      expect(page.css("[role='alert']").map { |alert| alert.text.strip }).to include(message)
      expect(page.text.scan(message).size).to eq(1)
      expect(page.at_css("textarea[name='moderation_action[public_reason]'][aria-invalid]")).to be_nil
      expect(current_sanction).to eq(second_sanction)
      expect(submitted_action_id).to eq(second_sanction.id.to_s)
    end

    it "shows a blank restoration reason once at the field and preserves existing help" do
      sanction = apply_sanction
      sign_in actor
      get new_path
      reason_field = "textarea[name='moderation_action[public_reason]']"
      form_page = Nokogiri::HTML(response.body)
      hint_ids = form_page.at_css(reason_field)["aria-describedby"].to_s.split

      expect {
        post create_path, params: {
          expected_action_id: sanction.id,
          moderation_action: { public_reason: "", internal_note: "Review note" }
        }
      }.not_to change { restoration_state }

      expect(response).to have_http_status(:unprocessable_content)
      page = Nokogiri::HTML(response.body)
      reason = page.at_css(reason_field)
      error_id = "#{reason['id']}_errors"
      message = I18n.t("moderation.restoration_reason_blank")
      expect(reason["aria-invalid"]).to eq("true")
      expect(reason["aria-describedby"].split).to contain_exactly(*hint_ids, error_id)
      expect(page.at_css("form [role='alert'] ##{error_id}").text).to eq(message)
      expect(page.at_css("textarea[name='moderation_action[internal_note]']").text.strip).to eq("Review note")
      expect(page.css("[role='alert']").map { |alert| alert.text.strip }).to eq([ message ])
      expect(page.text.scan(message).size).to eq(1)
    end

    it "rejects missing and invalid IDs without changing the sanction, history, or notifications" do
      sanction = apply_sanction
      sign_in actor
      expect(Notifications::ModerationNotifier).not_to receive(:schedule)

      invalid_ids = [ {}, { expected_action_id: 0 }, { expected_action_id: "#{sanction.id}invalid" } ]
      invalid_ids.each do |id_params|
        expect {
          post create_path, params: restoration_params.merge(id_params)
        }.not_to change { restoration_state }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(I18n.t("moderation.stale_restoration"))
        expect(current_sanction).to eq(sanction)
      end
    end
  end

  context "for account suspension" do
    let(:target) { member }
    let(:sanction_service) { Users::SuspendAccount }
    let(:current_action) { :current_suspension_action }
    let(:new_path) { new_admin_user_account_restoration_path(member) }
    let(:create_path) { admin_user_account_restorations_path(member) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for a platform jjaek hide" do
    let(:target) { jjaek }
    let(:sanction_service) { Jjaeks::Hide }
    let(:current_action) { :current_hide_action }
    let(:new_path) { new_admin_jjaek_restoration_path(jjaek) }
    let(:create_path) { admin_jjaek_restorations_path(jjaek) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for a group jjaek hide" do
    let(:actor) { group_admin }
    let(:target) { jjaek }
    let(:sanction_service) { Jjaeks::Hide }
    let(:current_action) { :current_hide_action }
    let(:new_path) { new_jjaek_group_restoration_path(jjaek) }
    let(:create_path) { jjaek_group_restorations_path(jjaek) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for a platform comment hide" do
    let(:target) { comment }
    let(:sanction_service) { Comments::Hide }
    let(:current_action) { :current_hide_action }
    let(:new_path) { new_admin_jjaek_comment_restoration_path(jjaek, comment) }
    let(:create_path) { admin_jjaek_comment_restorations_path(jjaek, comment) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for a group comment hide" do
    let(:actor) { group_admin }
    let(:target) { comment }
    let(:sanction_service) { Comments::Hide }
    let(:current_action) { :current_hide_action }
    let(:new_path) { new_jjaek_comment_group_restoration_path(jjaek, comment) }
    let(:create_path) { jjaek_comment_group_restorations_path(jjaek, comment) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for group operation suspension" do
    let(:target) { group }
    let(:sanction_service) { Groups::SuspendOperation }
    let(:current_action) { :current_operation_suspension_action }
    let(:new_path) { new_admin_group_operation_restoration_path(group) }
    let(:create_path) { admin_group_operation_restorations_path(group) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end

  context "for group member activity suspension" do
    let(:actor) { group_admin }
    let(:target) { group.group_memberships.create!(user: member, status: :active) }
    let(:sanction_service) { GroupMemberships::SuspendActivity }
    let(:current_action) { :current_activity_suspension_action }
    let(:new_path) { new_group_group_membership_activity_restoration_path(group, target) }
    let(:create_path) { group_group_membership_activity_restorations_path(group, target) }

    it_behaves_like "a restoration tied to the reviewed sanction"
  end
end
