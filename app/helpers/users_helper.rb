module UsersHelper
  AVATAR_SIZES = [ 128, 512 ].freeze
  SYSTEM_ADMIN_AVATARS = {
    128 => "avatars/system_admin_128.png",
    512 => "avatars/system_admin_512.png"
  }.freeze

  def user_display_name(user)
    user.global_admin? ? t("users.platform_operator_name") : user.name
  end

  def user_role_label(role)
    return t("classrooms.fields.teacher") if role.to_s == "lead_teacher"

    t("users.roles.#{role}")
  end

  def user_role_badge(role, label: user_role_label(role), compact: false, data: {})
    tag.span(label,
             class: class_names("inline-flex shrink-0 whitespace-nowrap rounded-full px-2 text-xs font-medium",
                                compact ? "py-0.5" : "py-1", user_role_badge_classes(role)),
             data: { role_badge: role }.merge(data))
  end

  def user_role_badge_classes(role)
    case role.to_s
    when "global_admin" then "bg-amber-100 text-amber-900"
    when "group_admin" then "bg-sky-100 text-sky-900"
    when "teacher", "lead_teacher" then "bg-emerald-100 text-emerald-800"
    when "teacher_unregistered" then "bg-stone-200 text-stone-700"
    else "bg-stone-100 text-stone-700"
    end
  end

  BOOKSHELF_TAB_CLASSES_BY_COLOR_KEY = {
    "stone" => {
      selected_border: "border-stone-900",
      selected: "bg-stone-900 text-white shadow-sm ring-2 ring-stone-200",
      unselected: "border-stone-200 bg-stone-50 text-stone-700 hover:border-stone-400 hover:bg-white hover:text-stone-900",
      count_selected: "text-stone-200",
      count_unselected: "text-stone-400",
      header: "bg-stone-50/80"
    },
    "red" => {
      selected_border: "border-red-700",
      selected: "bg-red-600 text-white shadow-sm ring-2 ring-red-100",
      unselected: "border-red-200 bg-red-50 text-red-700 hover:border-red-300 hover:bg-white hover:text-red-900",
      count_selected: "text-red-100",
      count_unselected: "text-red-400",
      header: "bg-red-50"
    },
    "orange" => {
      selected_border: "border-orange-700",
      selected: "bg-orange-500 text-white shadow-sm ring-2 ring-orange-100",
      unselected: "border-orange-200 bg-orange-50 text-orange-700 hover:border-orange-300 hover:bg-white hover:text-orange-900",
      count_selected: "text-orange-100",
      count_unselected: "text-orange-400",
      header: "bg-orange-50"
    },
    "yellow" => {
      selected_border: "border-yellow-600",
      selected: "bg-yellow-400 text-yellow-950 shadow-sm ring-2 ring-yellow-100",
      unselected: "border-yellow-200 bg-yellow-50 text-yellow-800 hover:border-yellow-300 hover:bg-white hover:text-yellow-950",
      count_selected: "text-yellow-800",
      count_unselected: "text-yellow-500",
      header: "bg-yellow-50"
    },
    "green" => {
      selected_border: "border-green-700",
      selected: "bg-green-600 text-white shadow-sm ring-2 ring-green-100",
      unselected: "border-green-200 bg-green-50 text-green-700 hover:border-green-300 hover:bg-white hover:text-green-900",
      count_selected: "text-green-100",
      count_unselected: "text-green-400",
      header: "bg-green-50"
    },
    "blue" => {
      selected_border: "border-blue-700",
      selected: "bg-blue-600 text-white shadow-sm ring-2 ring-blue-100",
      unselected: "border-blue-200 bg-blue-50 text-blue-700 hover:border-blue-300 hover:bg-white hover:text-blue-900",
      count_selected: "text-blue-100",
      count_unselected: "text-blue-400",
      header: "bg-blue-50"
    },
    "purple" => {
      selected_border: "border-purple-700",
      selected: "bg-purple-600 text-white shadow-sm ring-2 ring-purple-100",
      unselected: "border-purple-200 bg-purple-50 text-purple-700 hover:border-purple-300 hover:bg-white hover:text-purple-900",
      count_selected: "text-purple-100",
      count_unselected: "text-purple-400",
      header: "bg-purple-50"
    },
    "pink" => {
      selected_border: "border-pink-700",
      selected: "bg-pink-600 text-white shadow-sm ring-2 ring-pink-100",
      unselected: "border-pink-200 bg-pink-50 text-pink-700 hover:border-pink-300 hover:bg-white hover:text-pink-900",
      count_selected: "text-pink-100",
      count_unselected: "text-pink-400",
      header: "bg-pink-50"
    }
  }.freeze

  def bookshelf_visibility_label(bookshelf)
    t("bookshelves.visibility.#{bookshelf.visibility}")
  end

  def bookshelf_visibility_badge(bookshelf)
    colors = case bookshelf.visibility
    when "public" then "border-blue-200 bg-blue-50 text-blue-800"
    when "book_friends" then "border-green-200 bg-green-50 text-green-800"
    else "border-stone-200 bg-stone-100 text-stone-700"
    end

    tag.span(bookshelf_visibility_label(bookshelf),
             class: "inline-flex shrink-0 rounded-full border px-2.5 py-1 text-xs font-medium #{colors}",
             data: { bookshelf_visibility: bookshelf.visibility })
  end

  def bookshelf_tab_class(bookshelf, selected:)
    palette = bookshelf_color_palette(bookshelf)
    return palette.fetch(:unselected) unless selected

    "#{palette.fetch(:selected_border)} #{palette.fetch(:selected)}"
  end

  def bookshelf_selected_border_class(bookshelf)
    bookshelf_color_palette(bookshelf).fetch(:selected_border)
  end

  def bookshelf_tab_count_class(bookshelf, selected:)
    bookshelf_color_palette(bookshelf).fetch(selected ? :count_selected : :count_unselected)
  end

  def bookshelf_header_class(bookshelf)
    bookshelf_color_palette(bookshelf).fetch(:header)
  end

  def profile_follow_button_options(user)
    if current_user.follows?(user)
      return unless policy(user).unfollow?

      {
        label: t("users.actions.unfollow"),
        path: user_follow_path(user),
        method: :delete,
        class_name: secondary_profile_action_class
      }
    else
      return unless policy(user).follow?

      {
        label: t("users.actions.follow"),
        path: user_follow_path(user),
        class_name: primary_profile_action_class
      }
    end
  end

  def profile_book_friend_button_options(user, book_friendship)
    if book_friendship&.accepted?
      return unless policy(book_friendship).destroy?

      {
        label: t("users.actions.remove_book_friend"),
        path: user_book_friendship_path(user),
        method: :delete,
        class_name: secondary_profile_action_class
      }
    elsif book_friendship&.pending? && book_friendship.requester_id == current_user.id
      return unless policy(book_friendship).destroy?

      {
        label: t("users.actions.cancel_book_friend_request"),
        path: user_book_friendship_path(user),
        method: :delete,
        class_name: secondary_profile_action_class
      }
    elsif book_friendship&.pending? && book_friendship.addressee_id == current_user.id
      return unless policy(book_friendship).accept?

      {
        label: t("users.actions.accept_book_friend"),
        path: user_book_friendship_path(user),
        method: :patch,
        class_name: primary_profile_action_class
      }
    else
      friendship_request = BookFriendship.new(requester: current_user, addressee: user)
      return unless policy(friendship_request).create?

      {
        label: t("users.actions.request_book_friend"),
        path: user_book_friendship_path(user),
        class_name: secondary_profile_action_class
      }
    end
  end

  def user_avatar_path(user, size:)
    size = avatar_size(size)
    return SYSTEM_ADMIN_AVATARS.fetch(size) if user&.global_admin?
    return "avatars/withdrawn_user.svg" if user&.withdrawn?

    "avatars/user_profile_#{avatar_index_for(user).to_s.rjust(2, "0")}_#{size}.png"
  end

  def user_avatar_image(user, size:, **options)
    size = avatar_size(size)
    source = if user&.global_admin? || user&.withdrawn? || !user&.avatar&.attached?
      user_avatar_path(user, size:)
    else
      user_avatar_image_path(user, size: size)
    end

    image_tag source, **options
  end

  def user_avatar_link(user, image_class:, text_class:)
    name = user_display_name(user)
    link_to user_path(user), class: "flex min-w-0 items-center gap-3" do
      safe_join([
        user_avatar_image(user, size: 128, alt: name, class: image_class),
        tag.span(name, class: text_class)
      ])
    end
  end

  private

  def avatar_index_for(user)
    index = user&.default_avatar_index
    User::DEFAULT_AVATAR_INDEX_RANGE.cover?(index) ? index : 1
  end

  def avatar_size(size)
    size = size.to_i
    return size if AVATAR_SIZES.include?(size)

    raise ArgumentError, "unsupported avatar size"
  end

  def bookshelf_color_palette(bookshelf)
    BOOKSHELF_TAB_CLASSES_BY_COLOR_KEY.fetch(bookshelf.color_key, BOOKSHELF_TAB_CLASSES_BY_COLOR_KEY.fetch("stone"))
  end

  def primary_profile_action_class
    "ui-button ui-button-primary"
  end

  def secondary_profile_action_class
    "ui-button ui-button-secondary"
  end
end
