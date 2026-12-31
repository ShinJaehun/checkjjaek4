require "rails_helper"

RSpec.describe Classrooms::ModerateContent do
  let(:teacher) { User.create!(name: "Teacher", email: "moderation-service-teacher@example.com", password: "password123!", teacher: true) }
  let(:admin) { User.create!(name: "Admin", email: "moderation-service-admin@example.com", password: "password123!", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Readers", lifecycle_status: :active, approved_at: Time.current) }
  let(:student) { classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:post) { classroom.classroom_jjaeks.create!(student:, content: "Question") }
  let(:reply) { post.comments.create!(student:, content: "Follow-up") }

  def moderate(target = post, actor: teacher, operation: "hide", expected_action_id: nil, public_reason: "other")
    described_class.new(target, actor:, operation:, expected_action_id:, public_reason:, internal_note: "Audit memo").call!
  end

  it "delivers each public action to its student or User author with the exact linked audit" do
    teacher_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher post")
    teacher_reply = post.comments.create!(user: teacher, content: "Teacher reply")
    [ [ post, teacher, "jjaek" ], [ reply, teacher, "comment" ],
      [ teacher_post, admin, "jjaek" ], [ teacher_reply, admin, "comment" ],
      [ post, admin, "jjaek" ], [ reply, admin, "comment" ] ].each do |target, actor, kind|
      hide = moderate(target, actor:, expected_action_id: target.moderation_actions.maximum(:id))
      restore = moderate(target, actor:, operation: "restore", expected_action_id: hide.id, public_reason: "Resolved")

      { hide => "hidden", restore => "restored" }.each do |action, operation|
        notice = Notification.where(notifiable: action).sole
        expect(notice).to have_attributes(action: "classroom_#{kind}_#{operation}", actor:,
                                         recipient: target.user, recipient_student: target.student)
      end
    end
  end

  it "waits for the outer transaction and sends no notification for a rolled-back action" do
    post
    expect do
      ClassroomJjaek.transaction(requires_new: true) do
        moderate
        expect(Notification.where(recipient_student: student)).to be_empty
        raise ActiveRecord::Rollback
      end
    end.not_to change(Notification, :count)
    expect(post.reload).not_to be_hidden
    expect(post.moderation_actions).to be_empty

    action = nil
    ClassroomJjaek.transaction(requires_new: true) do
      action = moderate
      expect(Notification.where(notifiable: action)).to be_empty
    end
    expect(Notification.where(notifiable: action).sole.recipient_student).to eq(student)
  end

  it "keeps the committed state and audit if delivery fails" do
    allow(Notification).to receive(:notify_once).and_raise(ActiveRecord::RecordInvalid.new(Notification.new))
    expect(Rails.logger).to receive(:error).with(/Moderation notification delivery failed.*classroom_jjaek_hidden.*RecordInvalid/)

    action = moderate

    expect(Notification.where(notifiable: action)).to be_empty
    expect(post.reload).to be_hidden
    expect(post.moderation_actions.sole).to eq(action)
  end

  it "does not notify for self moderation, private content, stale requests, or author deletion" do
    own_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Own post")
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private post")
    private_reply = private_post.comments.create!(student:, content: "Private reply")
    hide = moderate

    expect do
      expect { moderate(own_post) }.to raise_error(Pundit::NotAuthorizedError)
      [ private_post, private_reply ].each do |target|
        expect { moderate(target, actor: admin) }.to raise_error(Pundit::NotAuthorizedError)
      end
      expect { moderate }.to raise_error(described_class::StaleAction)
      post.remove!
    end.not_to change(Notification, :count)
    expect(Notification.where(notifiable: hide).size).to eq(1)
  end

  it "rolls back a hide or restore when its audit reason is invalid" do
    expect { moderate(public_reason: "bad reason") }.to raise_error(ActiveRecord::RecordInvalid)
    expect(post.reload).not_to be_hidden
    expect(post.moderation_actions).to be_empty

    hide = moderate
    expect { moderate(operation: "restore", expected_action_id: hide.id, public_reason: " ") }.to raise_error(ActiveRecord::RecordInvalid)
    expect(post.reload).to be_hidden
    expect(post.moderation_actions.sole).to eq(hide)
  end

  it "rejects duplicate actions and stale forms across moderation cycles" do
    first_hide = moderate
    expect { moderate }.to raise_error(described_class::StaleAction)
    restore = moderate(operation: "restore", expected_action_id: first_hide.id, public_reason: "Resolved")
    expect(restore.reversal_of).to eq(first_hide)
    expect { moderate }.to raise_error(described_class::StaleAction)

    current_hide = moderate(expected_action_id: restore.id)
    expect { moderate(operation: "restore", expected_action_id: first_hide.id) }.to raise_error(described_class::StaleAction)
    expect(ModerationAction.current_hide_for(post)).to eq(current_hide)
    expect(post.moderation_actions).to contain_exactly(first_hide, restore, current_hide)
  end

  it "persists the state and its matching audit when the loaded column list is stale" do
    [ post, reply ].each do |target|
      allow(target.class).to receive(:column_names).and_wrap_original do |column_names|
        column_names.call - [ "hidden_at" ]
      end

      hide = moderate(target)
      expect(target.reload.hidden_at).to be_present
      expect(ModerationAction.current_hide_for(target)).to eq(hide)

      restore = moderate(target, operation: "restore", expected_action_id: hide.id, public_reason: "Resolved")
      expect(target.reload.hidden_at).to be_nil
      expect(restore.reversal_of).to eq(hide)
      expect(ModerationAction.current_hide_for(target)).to be_nil
    end
  end

  it "does not append another hide to an inconsistent row with an unreversed audit" do
    historical_hide = ModerationAction.create!(target: post, actor: teacher, action_type: :hide,
                                               moderation_authority: "classroom", public_reason: "other")

    expect { moderate(expected_action_id: historical_hide.id) }.to raise_error(described_class::StaleAction)
    expect(post.moderation_actions.sole).to eq(historical_hide)
    expect(post.reload.hidden_at).to be_nil
  end

  it "keeps parent and comment state separate and allows only platform reversal of a platform hide" do
    parent_hide = moderate
    reply_hide = moderate(reply, actor: admin)
    expect(parent_hide).to have_attributes(actor: teacher, moderation_authority: "classroom")
    expect(reply_hide).to have_attributes(actor: admin, moderation_authority: "platform")

    expect { moderate(reply, operation: "restore", expected_action_id: reply_hide.id) }.to raise_error(Pundit::NotAuthorizedError)
    restoration = moderate(actor: admin, operation: "restore", expected_action_id: parent_hide.id, public_reason: "Reviewed")
    expect(restoration).to have_attributes(reversal_of: parent_hide, moderation_authority: "platform")
    expect(post.reload).not_to be_hidden
    expect(reply.reload).to be_hidden
  end

  it "keeps deleted parent audit history and refuses to restore the deleted target" do
    reply
    hide = moderate
    post.remove!

    expect { moderate(actor: admin, operation: "restore", expected_action_id: hide.id) }.to raise_error(Pundit::NotAuthorizedError)
    expect(post.reload).to be_deleted
    expect(post).to be_hidden
    expect(post.moderation_actions.sole).to eq(hide)
    expect(moderate(reply, actor: admin).target).to eq(reply)
  end
end
