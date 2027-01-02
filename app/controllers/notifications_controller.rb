class NotificationsController < Classrooms::PortalController
  def index
    authorize Notification
    return head :not_acceptable unless request.negotiate_mime([ Mime[:html] ])

    inbox = policy_scope(Notification)
    unread = inbox.unread
    # Capture unread IDs across the inbox before loading any page associations.
    unread_ids = unread.ids
    @unread_notification_ids = unread_ids.to_set
    @notification_page = Admin::InventoryPage.new(inbox.recent, page: params[:page], fixed_per_page: 20)
    @notifications = @notification_page.records.includes(:notifiable, :actor_student, actor: { avatar_attachment: :blob }).to_a
    prepare_notification_display_data
    mark_notifications_as_read(unread, unread_ids) if request.get? && !prefetch_request?
    render :index, formats: :html
  end

  private

  def prefetch_request?
    %w[X-Sec-Purpose Sec-Purpose Purpose].any? do |header|
      request.headers[header].to_s.split(/[;,\s]+/).any? { |purpose| purpose.casecmp?("prefetch") }
    end
  end

  def prepare_notification_display_data
    # Policy results are shared by the card message and destination during rendering.
    @notification_policy_results = {}
    notifiables = @notifications.filter_map(&:notifiable)
    events = notifiables.grep(GroupLifecycleEvent) + notifiables.grep(GroupMembershipEvent)
    group_notifiables = events + notifiables.grep(Announcement)
    preload_notification_associations(group_notifiables, :group)
    group_transfer_events = notifiables.grep(GroupAdminTransferEvent)
    preload_notification_associations(group_transfer_events, admin_transfer_request: :group)
    preload_notification_associations(notifiables.grep(ClassroomLifecycleEvent), :classroom)
    transfer_events = @notifications.select(&:classroom_transfer_workflow?).filter_map(&:notifiable)
    preload_notification_associations(transfer_events, :transfer_request)
    transfer_requests = transfer_events.filter_map(&:transfer_request)
    preload_notification_associations(transfer_requests, {
      requester: { avatar_attachment: :blob },
      previous_teacher: { avatar_attachment: :blob },
      target_teacher: { avatar_attachment: :blob }
    })
    actions = notifiables.grep(ModerationAction)
    targeted_actions = actions.select { |action| action.target_type.in?(%w[Group Jjaek Comment ClassroomJjaek ClassroomComment]) }
    preload_notification_associations(targeted_actions, :target)
    targets = targeted_actions.filter_map(&:target)

    classroom_comments = notifiables.grep(ClassroomComment) + targets.grep(ClassroomComment)
    preload_notification_associations(classroom_comments, :classroom_jjaek)
    classroom_posts = notifiables.grep(ClassroomJjaek) + targets.grep(ClassroomJjaek) + classroom_comments.filter_map(&:classroom_jjaek)
    preload_notification_associations(classroom_posts, [ :student, :target_student, { classroom: :teacher } ])

    comments = notifiables.grep(Comment) + targets.grep(Comment)
    preload_notification_associations(comments, :jjaek)
    jjaeks = notifiables.grep(Jjaek) + targets.grep(Jjaek) + comments.filter_map(&:jjaek)
    preload_notification_associations(jjaeks, [ :group, :quoted_jjaek ])
    sources = jjaeks.filter_map(&:quoted_jjaek)
    preload_notification_associations(sources, :group)
    friend_posts = (jjaeks + sources).select { |jjaek| jjaek.group_id.nil? && jjaek.book_friends? }
    preload_notification_associations(friend_posts, :user)

    group_ids = actions.select { |action| action.target_type.in?(%w[GroupMembership GroupMemberBan]) }
      .filter_map(&:membership_group_id).uniq
    groups = Group.where(id: group_ids).index_by(&:id)
    @notification_membership_groups_by_id = group_ids.to_h { |id| [ id, groups[id] ] }

    thumbnail_groups = (group_notifiables + jjaeks).filter_map(&:group) + targets.grep(Group) + groups.values
    thumbnail_groups.concat(group_transfer_events.filter_map { |event| event.admin_transfer_request&.group })
    preload_notification_associations(thumbnail_groups, :profile_image_attachment)
  end

  def preload_notification_associations(records, associations)
    return if records.empty?

    ActiveRecord::Associations::Preloader.new(records:, associations:).call
  end

  def mark_notifications_as_read(unread, unread_ids)
    return if unread_ids.empty?

    now = Time.current
    unread.where(id: unread_ids).update_all(read_at: now, updated_at: now)
  end
end
