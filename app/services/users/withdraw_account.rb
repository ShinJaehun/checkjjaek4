module Users
  class WithdrawAccount
    class Error < StandardError; end
    class InvalidPassword < Error; end
    class AlreadyWithdrawn < Error; end
    class Suspended < Error; end
    class GlobalAdmin < Error; end
    class ActiveGroupAdmin < Error
      attr_reader :group_names

      def initialize(group_names)
        @group_names = group_names
        super()
      end
    end
    class PendingGroupHasContent < Error; end
    class PendingClassroomCancellationFailed < Error; end
    class ActiveClassroomTeacher < Error
      attr_reader :classroom_names

      def initialize(classroom_names)
        @classroom_names = classroom_names
        super()
      end
    end

    def initialize(user, current_password:)
      @user = user
      @current_password = current_password
    end

    def call!
      User.transaction do
        # Acquire the affected Group locks before anonymization can take a stronger User lock.
        user.with_lock("FOR NO KEY UPDATE") do
          validate_withdrawal!
          GroupAdminTransferRequest.cancel_pending_for_account!(user, actor: user, change: :withdrawn)
          cancel_pending_groups!
          cancel_pending_classrooms!
          anonymize_registration_invitations!
          anonymize!
          clean_group_memberships!
          clean_social_data!
          clean_personal_reading_data!
        end
      end

      user
    end

    private

    attr_reader :user, :current_password

    def validate_withdrawal!
      raise AlreadyWithdrawn if user.withdrawn?
      raise Suspended if user.suspended?
      raise InvalidPassword unless user.valid_password?(current_password)
      raise GlobalAdmin if user.global_admin?

      @administered_groups = user.administered_groups.order(:id).lock.to_a
      active_groups = administered_groups.select(&:active?).map(&:name)
      raise ActiveGroupAdmin.new(active_groups) if active_groups.any?

      active_classrooms = user.taught_classrooms.active.pluck(:name)
      raise ActiveClassroomTeacher.new(active_classrooms) if active_classrooms.any?
    end

    def cancel_pending_groups!
      administered_groups.select(&:pending_approval?).each do |group|
        if group.closed_at.present?
          group.cancel_reactivation_for_withdrawal!
        else
          begin
            group.cancel_pending_application_for_withdrawal!
          rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotDestroyed
            raise PendingGroupHasContent
          end
        end
      end
    end

    def cancel_pending_classrooms!
      Classrooms::TeacherAccountChanges.account_withdrawn!(user)
    rescue ActiveRecord::RecordInvalid
      raise PendingClassroomCancellationFailed
    end

    def anonymize!
      replacement_password = SecureRandom.hex(32)
      # Keep handle reserved on the withdrawn row, but never use it for public lookup or URLs.
      user.update!(
        name: User::WITHDRAWN_NAME,
        email: "withdrawn-#{user.id}-#{SecureRandom.hex(8)}@users.invalid",
        password: replacement_password,
        password_confirmation: replacement_password,
        default_avatar_index: nil,
        withdrawn_at: Time.current,
        reset_password_token: nil,
        reset_password_sent_at: nil,
        remember_created_at: nil
      )
    end

    def anonymize_registration_invitations!
      linked_invitations = RegistrationInvitation.where(user_id: user.id)
      unlinked_invitations = RegistrationInvitation.where(email: user.email, user_id: nil)
      if linked_invitations.where.not(consumed_at: nil).where.not(email: user.email).exists?
        # A legacy email change can make a pending invitation match the wrong account.
        unlinked_invitations = unlinked_invitations.where.not(canceled_at: nil)
          .or(unlinked_invitations.where.not(consumed_at: nil))
          .or(unlinked_invitations.where(expires_at: ..Time.current))
      end

      linked_invitations.or(unlinked_invitations).find_each do |invitation|
        attributes = { email: invitation.anonymized_email, user: nil }
        attributes[:canceled_at] = Time.current if invitation.active?
        invitation.update!(attributes)
      end
    end

    def clean_group_memberships!
      user.group_memberships.find_each(&:destroy!)
    end

    def clean_social_data!
      user.received_notifications.where.not(action: Notification::CLASSROOM_PRIVATE_ACTIONS).destroy_all
      user.sent_notifications.where(action: Notification::PERSONAL_INTERACTION_ACTIONS).destroy_all
      user.active_follows.destroy_all
      user.passive_follows.destroy_all
      user.requested_book_friendships.destroy_all
      user.received_book_friendships.destroy_all
      user.likes.destroy_all
    end

    def clean_personal_reading_data!
      # Reading writes acquire the same User row lock before accessing these records.
      user.book_activities.destroy_all
      user.bookshelf_entries.destroy_all
      user.user_books.destroy_all
      user.bookshelves.delete_all
    end

    def administered_groups
      @administered_groups || []
    end
  end
end
