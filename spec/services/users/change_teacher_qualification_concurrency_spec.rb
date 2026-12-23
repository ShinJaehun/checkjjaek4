require "rails_helper"

RSpec.describe "Concurrent teacher qualification changes" do
  self.use_transactional_tests = false

  before do
    suffix = SecureRandom.hex(6)
    @admins = [
      User.create!(name: "First admin", email: "first-teacher-admin-#{suffix}@example.com", password: "password123!", global_admin: true),
      User.create!(name: "Second admin", email: "second-teacher-admin-#{suffix}@example.com", password: "password123!", global_admin: true)
    ]
    @user = User.create!(name: "Reader", email: "teacher-concurrent-reader-#{suffix}@example.com", password: "password123!")
  end

  after do
    TeacherQualificationChange.where(user_id: @user.id).delete_all
    @user.destroy!
    @admins.each(&:destroy!)
  end

  def concurrent_changes(action, expected_change_id: nil)
    user_id = @user.id
    ready = Queue.new
    start = Queue.new

    attempts = @admins.map do |admin|
      Thread.new(admin.id) do |admin_id|
        ActiveRecord::Base.connection_pool.with_connection do
          actor = User.find(admin_id)
          user = User.find(user_id)
          ready << true
          start.pop

          begin
            Users::ChangeTeacherQualification.new(
              user, actor:, action:, reason: "School assignment change", expected_change_id:
            ).call!
            :changed
          rescue Users::ChangeTeacherQualification::InvalidState
            :rejected
          end
        end
      end
    end

    @admins.size.times { ready.pop }
    @admins.size.times { start << true }

    attempts.map(&:value)
  end

  it "records one grant and one revocation for each pair of simultaneous requests" do
    expect(concurrent_changes(:grant)).to contain_exactly(:changed, :rejected)
    expect(@user.reload).to be_teacher
    expect(@user.teacher_qualification_changes.pluck(:action)).to eq([ "grant" ])

    grant = @user.teacher_qualification_changes.last
    expect(concurrent_changes(:revoke, expected_change_id: grant.id)).to contain_exactly(:changed, :rejected)
    expect(@user.reload).not_to be_teacher
    expect(@user.teacher_qualification_changes.order(:id).pluck(:action)).to eq(%w[grant revoke])
  end
end
