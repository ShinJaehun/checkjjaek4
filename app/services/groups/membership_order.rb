module Groups
  class MembershipOrder
    State = Struct.new(:memberships, :past_groups, :past_states, :hidden_group_ids) do
      def groups
        memberships.map(&:group) + past_groups
      end

      def membership_ids
        memberships.map(&:id)
      end

      def visible_membership_ids(ordered_ids: membership_ids, excluded: hidden_group_ids)
        hidden = excluded.to_set
        ordered_ids - memberships.filter_map { |membership| membership.id if hidden.include?(membership.group_id) }
      end

      def excluded_group_ids
        hidden_group_ids & groups.map(&:id)
      end

      def version(user_id)
        positions = memberships.map { |membership| [ membership.id, membership.position ] }
        Digest::SHA256.hexdigest([ user_id, roster, positions, hidden_group_ids ].to_json)
      end

      def roster
        member_states = memberships.sort_by(&:id).map do |membership|
          [ membership.id, membership.group_id, membership.moderation_status ]
        end
        group_states = groups.sort_by(&:id).map do |group|
          [ group.id, group.lifecycle_status, group.operation_suspended_at, group.closed_at ]
        end
        [ member_states, group_states, past_states ]
      end
    end

    def initialize(user:, current_groups:, past_groups:)
      @user = user
      @current_groups = current_groups
      @past_groups = past_groups
    end

    def state
      memberships = GroupMembership.displayed_for(user: @user, groups: @current_groups).preload(:group).to_a
      past_groups = @past_groups
        .select(:id, :name, :group_type, :lifecycle_status, :operation_suspended_at, :closed_at, :brand_color).index_by(&:id)
      past_states = GroupMembershipEvent.past_states_for(user: @user, groups: past_groups.values)
      hidden_group_ids = @user.group_list_hidings.order(:group_id).pluck(:group_id)

      State.new(memberships, past_groups.values_at(*past_states.keys), past_states, hidden_group_ids)
    end

    def save!(version:, draft:)
      ordered_ids, excluded_ids = parse_draft(draft)

      @user.with_lock("FOR NO KEY UPDATE", requires_new: true) do
        Group.uncached do
          # Match the group-then-membership lock order used by membership and moderation actions.
          # Include pending memberships and invitations so approval or acceptance waits for this save.
          membership_groups = Group.where(id: @user.group_memberships.select(:group_id))
          locked_ids = @current_groups.or(@past_groups).or(membership_groups).order(:id).lock("FOR SHARE").pluck(:id)
          @user.group_memberships.where(group_id: locked_ids).order(:id).lock("FOR NO KEY UPDATE").load
          before = state
          group_ids = before.groups.map(&:id)
          raise GroupMembership::InvalidOrder unless (group_ids - locked_ids).empty? &&
            version == before.version(@user.id) && (excluded_ids - group_ids).empty?

          newly_excluded = excluded_ids - before.excluded_group_ids
          restored = before.excluded_group_ids - excluded_ids
          hide_groups = before.groups.index_by(&:id).values_at(*newly_excluded)
          raise GroupMembership::InvalidOrder unless hide_groups.all? { |group| GroupPolicy.new(@user, group).hide_from_list? }

          current_order = before.membership_ids
          raise GroupMembership::InvalidOrder unless ordered_ids.sort == current_order.sort

          hide_groups.each { |group| @user.group_list_hidings.create!(group:) }
          @user.group_list_hidings.where(group_id: restored).delete_all if restored.any?
          if ordered_ids != current_order
            GroupMembership.reorder_for!(user: @user, groups: @current_groups, ordered_ids:)
          end

          after = state
          expected_hidden = (before.hidden_group_ids + newly_excluded - restored).sort
          expected_visible = before.visible_membership_ids(ordered_ids:, excluded: excluded_ids)
          raise GroupMembership::InvalidOrder unless after.roster == before.roster &&
            after.membership_ids == ordered_ids && after.visible_membership_ids == expected_visible &&
            after.hidden_group_ids == expected_hidden
        end
      end
    end

    private

    def parse_draft(draft)
      raise GroupMembership::InvalidOrder unless draft.is_a?(String)

      values = JSON.parse(draft)
      raise GroupMembership::InvalidOrder unless values.is_a?(Hash)

      [ parse_ids(values["membership_ids"]), parse_ids(values["excluded_group_ids"]) ]
    rescue JSON::ParserError
      raise GroupMembership::InvalidOrder
    end

    def parse_ids(values)
      unless values.is_a?(Array) && values.all? { |id| id.to_s.match?(/\A[1-9]\d*\z/) }
        raise GroupMembership::InvalidOrder
      end

      ids = values.map(&:to_i)
      raise GroupMembership::InvalidOrder unless ids.uniq == ids

      ids
    end
  end
end
