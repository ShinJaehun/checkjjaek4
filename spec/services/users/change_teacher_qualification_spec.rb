require "rails_helper"

RSpec.describe Users::ChangeTeacherQualification do
  let(:actor) { User.create!(name: "Admin", email: "teacher-service-admin@example.com", password: "password123!", global_admin: true) }
  let(:user) { User.create!(name: "Reader", email: "teacher-service-reader@example.com", password: "password123!") }

  def change_qualification(action, reason: "School assignment", expected_change_id: nil)
    described_class.new(user, actor:, action:, reason:, expected_change_id:).call!
  end

  it "grants, revokes and regrants qualification with a separate audit for every transition" do
    expect { change_qualification(:grant) }.not_to change(ModerationAction, :count)
    grant = user.teacher_qualification_changes.last
    expect(user.reload).to be_teacher
    expect(grant).to have_attributes(user:, actor:, action: "grant", reason: "School assignment")
    expect(grant.created_at).to be_present

    change_qualification(:revoke, reason: "Assignment ended", expected_change_id: grant.id)
    revoke = user.teacher_qualification_changes.last
    expect(user.reload).not_to be_teacher
    expect(revoke).to have_attributes(actor:, action: "revoke", reason: "Assignment ended")

    change_qualification(:grant, expected_change_id: revoke.id)
    expect(user.reload).to be_teacher
    expect(user.teacher_qualification_changes.order(:id).pluck(:action)).to eq(%w[grant revoke grant])
    expect(user).not_to be_global_admin
    expect(user.moderation_status).to eq(:active)
  end

  it "grants and revokes qualification with an audit even when the memo is missing or blank" do
    described_class.new(user, actor:, action: :grant, expected_change_id: nil).call!
    grant = user.teacher_qualification_changes.last
    expect(user.reload).to be_teacher
    expect(grant).to have_attributes(user:, actor:, action: "grant", reason: nil)
    expect(grant.created_at).to be_present

    change_qualification(:revoke, reason: " \t\n ", expected_change_id: grant.id)
    revoke = user.teacher_qualification_changes.last
    expect(user.reload).not_to be_teacher
    expect(revoke).to have_attributes(user:, actor:, action: "revoke", reason: nil)
    expect(revoke.created_at).to be_present
    expect(user.teacher_qualification_changes).to contain_exactly(grant, revoke)

    change_qualification(:grant, reason: "", expected_change_id: revoke.id)
    expect(user.reload).to be_teacher
    expect(user.teacher_qualification_changes.last.reason).to be_nil
  end

  it "rolls back both grant and revoke if audit persistence fails, regardless of memo" do
    allow(TeacherQualificationChange).to receive(:create!).and_raise(
      ActiveRecord::RecordInvalid.new(TeacherQualificationChange.new)
    )

    expect { change_qualification(:grant) }.to raise_error(ActiveRecord::RecordInvalid)
    expect(user.reload).not_to be_teacher
    expect(user.teacher_qualification_changes).to be_empty

    allow(TeacherQualificationChange).to receive(:create!).and_call_original
    change_qualification(:grant)
    grant = user.teacher_qualification_changes.last

    allow(TeacherQualificationChange).to receive(:create!).and_raise(
      ActiveRecord::RecordInvalid.new(TeacherQualificationChange.new)
    )
    expect {
      change_qualification(:revoke, reason: nil, expected_change_id: grant.id)
    }.to raise_error(ActiveRecord::RecordInvalid)
    expect(user.reload).to be_teacher
    expect(user.teacher_qualification_changes).to contain_exactly(grant)
  end

  it "rejects duplicate and outdated actions, including a replay after an intervening cycle" do
    change_qualification(:grant)
    grant = user.teacher_qualification_changes.last
    expect {
      change_qualification(:grant, expected_change_id: grant.id)
    }.to raise_error(described_class::InvalidState)

    change_qualification(:revoke, expected_change_id: grant.id)
    revoke = user.teacher_qualification_changes.last
    expect {
      change_qualification(:revoke, expected_change_id: revoke.id)
    }.to raise_error(described_class::InvalidState)
    expect { change_qualification(:grant) }.to raise_error(described_class::InvalidState)

    expect(user.reload).not_to be_teacher
    expect(user.teacher_qualification_changes).to contain_exactly(grant, revoke)
  end

  it "rechecks the actor's current authority under lock" do
    actor
    User.find(actor.id).update_column(:global_admin, false)

    expect { change_qualification(:grant) }.to raise_error(Pundit::NotAuthorizedError)
    expect(user.reload).not_to be_teacher
    expect(user.teacher_qualification_changes).to be_empty
  end

  %i[suspended_at withdrawn_at].each do |restricted_at|
    it "rechecks the target under lock when #{restricted_at} is set after preparing the registration" do
      service = described_class.new(user, actor:, action: :grant, expected_change_id: nil)
      User.find(user.id).update!(restricted_at => Time.current)
      expect(user.moderation_status).to eq(:active)

      expect { service.call! }.to raise_error(Pundit::NotAuthorizedError)
      expect(user.reload).not_to be_teacher
      expect(user.public_send(restricted_at)).to be_present
      expect(user.teacher_qualification_changes).to be_empty
    end
  end

  it "denies a global admin's own Teacher grant without changing their role or audit history" do
    service = described_class.new(User.find(actor.id), actor:, action: :grant,
                                  reason: "Teaching assignment", expected_change_id: nil)
    expect { service.call! }.to raise_error(Pundit::NotAuthorizedError)

    expect(actor.reload).not_to be_teacher
    expect(actor).to be_global_admin
    expect(actor.teacher_qualification_changes).to be_empty
  end
end
