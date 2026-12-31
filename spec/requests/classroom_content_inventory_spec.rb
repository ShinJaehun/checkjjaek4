require "rails_helper"

RSpec.describe "Classroom content management", type: :request do
  let(:teacher) { create_user("Lead", teacher: true) }
  let(:admin) { create_user("Admin", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading classroom", approved_at: Time.current, lifecycle_status: :active) }
  let(:student) { classroom.students.create!(name: "Student Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:teacher_path) { content_classroom_path(classroom) }
  let(:admin_path) { content_admin_classroom_path(classroom) }

  def create_user(name, **attributes)
    User.create!(name:, email: "inventory-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def thread_ids
    page.css("[data-thread-id]").map { |thread| thread["data-thread-id"].to_i }
  end

  def row_ids
    page.css("#classroom_content_timeline tbody tr").map { |row| row["id"] }
  end

  it "keeps private and other classroom activity out of matching threads and the count for both roles" do
    root = classroom.classroom_jjaeks.create!(student:, content: "Public post")
    comment = root.comments.create!(user: teacher, content: "Public reply")
    earlier_comment = root.comments.create!(student:, content: "Earlier public reply", created_at: 1.minute.ago)
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private question")
    private_post.comments.create!(user: teacher, content: "Secret reply")
    other_teacher = create_user("Other", teacher: true)
    other_classroom = Classroom.create!(teacher: other_teacher, name: "Other classroom", approved_at: Time.current, lifecycle_status: :active)
    other_classroom.classroom_jjaeks.create!(user: other_teacher, content: "Different classroom post")

    { teacher => teacher_path, admin => admin_path }.each do |actor, path|
      sign_in actor
      get path
      expect(response).to have_http_status(:ok)
      expect(thread_ids).to eq([ root.id ])
      expect(page.css("[data-mobile-thread-id]").map { |thread| thread["data-mobile-thread-id"] }).to eq([ root.id.to_s ])
      expect(page.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.all", count: 1))
      expect(row_ids).to eq([ "classroom_content_classroom_jjaek_#{root.id}", "classroom_content_classroom_comment_#{earlier_comment.id}", "classroom_content_classroom_comment_#{comment.id}" ])
      expect(page.css("[data-mobile-thread-id] ol > li[id]").map { |card| card["id"].sub("classroom_content_card_", "classroom_content_") }).to eq(row_ids)
      expect(page.at_css("#classroom_content_classroom_comment_#{comment.id} td:first-child [data-thread-connector]")).to be_present
      expect(page.at_css("a[href='#{classroom_student_profile_path(classroom, student)}']")).to be_present
      expect(page.css("[data-field='author'] a[href='#{classroom_teacher_profile_path(classroom)}']").size).to eq(2)
      search_label = I18n.t(actor == admin ? "content_inventory.filters.admin_search" : "content_inventory.filters.search")
      expect(page.at_css("input[name='content_q'][aria-label='#{search_label}'][placeholder='#{search_label}']")).to be_present
      comment_card = page.at_css("#classroom_content_card_classroom_comment_#{comment.id}")
      expect(comment_card.at_css("[data-field='author'] .truncate[title='#{teacher.name}']").text.strip).to eq(teacher.name)
      meta_row = actor == admin ? "content-meta" : "author"
      expect(comment_card.at_css("[data-field='#{meta_row}'] [data-activity-kind='comments']")).to be_present
      expect(page.at_css("a[href='#{classroom_jjaek_path(classroom, root, comments: '1', anchor: "classroom_comment_#{comment.id}")}']")).to be_present
      expect(page.text).not_to include("Private question", "Secret reply", "Different classroom post")

      get path, params: { content: "comments", content_q: "Secret reply" }
      expect(row_ids).to be_empty
      expect(page.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.comments", count: 0))
      expect(page.at_css("#classroom_content_timeline").text).to include(I18n.t("content_inventory.no_matches"))
    end
  end

  it "shows only policy-authorized hide, restore and history links for each target" do
    own_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher post")
    student_post = classroom.classroom_jjaeks.create!(student:, content: "Student post")
    classroom_hidden = student_post.comments.create!(student:, content: "Classroom-hidden reply")
    platform_hidden = student_post.comments.create!(student:, content: "Platform-hidden reply")
    Classrooms::ModerateContent.new(classroom_hidden, actor: teacher, operation: "hide", public_reason: "other").call!
    Classrooms::ModerateContent.new(platform_hidden, actor: admin, operation: "hide", public_reason: "other").call!

    platform_history_path = classroom_jjaek_path(classroom, student_post, comments: "1",
      anchor: "moderation_history_classroom_comment_#{platform_hidden.id}")

    sign_in teacher
    get teacher_path
    expect(page.at_css("#classroom_content_classroom_jjaek_#{own_post.id} [data-jjaek-moderation-action]")).to be_nil
    expect(page.at_css("#classroom_content_classroom_jjaek_#{student_post.id} [data-jjaek-moderation-action]")).to be_present
    expect(page.at_css("#classroom_content_classroom_comment_#{classroom_hidden.id} [data-comment-moderation-action]")).to be_present
    expect(page.at_css("#classroom_content_classroom_comment_#{platform_hidden.id} [data-comment-moderation-action]")).to be_nil
    expect(page.at_css("a[href='#{platform_history_path}']")).to be_nil

    sign_in admin
    get admin_path
    context = { return_to: "admin_classroom_content" }
    own_hide_path = new_classroom_jjaek_moderation_path(classroom, own_post, **context, operation: "hide")
    student_hide_path = new_classroom_jjaek_moderation_path(classroom, student_post, **context, operation: "hide")
    classroom_restore_path = new_classroom_jjaek_comment_moderation_path(classroom, student_post, classroom_hidden, **context, operation: "restore")
    platform_restore_path = new_classroom_jjaek_comment_moderation_path(classroom, student_post, platform_hidden, **context, operation: "restore")
    [ own_hide_path, student_hide_path, classroom_restore_path, platform_restore_path, platform_history_path ].each do |path|
      expect(page.at_css("a[href='#{path}']")).to be_present
    end
  end

  it "admits hidden text to the list and search only when the viewer can read that specific target" do
    hidden_post = classroom.classroom_jjaeks.create!(student:, content: "Platform guarded original")
    teacher_reply = hidden_post.comments.create!(user: teacher, content: "My independent reply")
    hidden_reply = hidden_post.comments.create!(student:, content: "Platform guarded reply")
    own_post = classroom.classroom_jjaeks.create!(user: teacher, content: "My platform guarded post")
    classroom_post = classroom.classroom_jjaeks.create!(student:, content: "Classroom guarded original")
    Classrooms::ModerateContent.new(classroom_post, actor: teacher, operation: "hide", public_reason: "other").call!
    [ hidden_post, hidden_reply, own_post ].each do |target|
      Classrooms::ModerateContent.new(target, actor: admin, operation: "hide", public_reason: "other", internal_note: "Platform audit note").call!
    end

    sign_in teacher
    get teacher_path
    expect(page.text).to include(own_post.content, teacher_reply.content, classroom_post.content, hidden_post.content, hidden_reply.content)
    expect(page.text).to include(I18n.t("classroom_feed.moderation.hidden_jjaek_by_platform"), I18n.t("classroom_feed.moderation.hidden_comment_by_platform"))
    expect(response.body).not_to include("Platform audit note")
    [ hidden_post, hidden_reply ].each do |target|
      get teacher_path, params: { content_q: target.content, content_status: "hidden" }
      expect(thread_ids).to eq([ hidden_post.id ])
      expect(page.at_css("[data-field='content-count']").text).to eq(I18n.t("content_inventory.counts.all", count: 1))
      section = target.is_a?(ClassroomComment) ? "comments" : "jjaeks"
      [ target.content, student.name ].each do |term|
        get teacher_path, params: { content: section, content_q: term, content_status: "hidden" }
        row = page.at_css("#classroom_content_#{target.model_name.singular}_#{target.id}")
        expect(row.at_css("[data-field='excerpt']").text).to eq(target.content)
        expect(row.at_css("[data-field='author']").text.strip).to eq(student.name)
        expect(row.css("[data-action-slot='history'] a, [data-action-slot='moderation'] a")).to be_empty
      end
    end
    get teacher_path, params: { content_q: teacher_reply.content, content: "comments", content_status: "active" }
    expect(row_ids).to eq([ "classroom_content_classroom_comment_#{teacher_reply.id}" ])
    expect(page.text).not_to include(hidden_post.content, hidden_reply.content)
    get teacher_path, params: { content_q: own_post.content, content_status: "hidden" }
    expect(thread_ids).to eq([ own_post.id ])
    get teacher_path, params: { content_q: classroom_post.content, content_status: "hidden" }
    expect(thread_ids).to eq([ classroom_post.id ])

    sign_in admin
    get admin_path, params: { content_q: hidden_post.content, content_status: "active" }
    expect(thread_ids).to be_empty
    get admin_path, params: { content_q: teacher_reply.content, content_status: "hidden" }
    expect(thread_ids).to be_empty

    [ hidden_post, hidden_reply ].each do |target|
      get admin_path, params: { content_q: target.content, content_status: "hidden" }
      expect(thread_ids).to eq([ hidden_post.id ])
      expect(page.text).to include(target.content)
    end
    get classroom_jjaek_path(classroom, hidden_post, comments: "1")
    expect(response.body).to include(hidden_post.content, hidden_reply.content, "Platform audit note")
  end

  it "limits platform-hidden originals and management search to the replacement teacher after reassignment" do
    replacing_teacher = create_user("Replacement", teacher: true)
    hidden_post = classroom.classroom_jjaeks.create!(student:, content: "Hidden original after reassignment")
    hidden_reply = hidden_post.comments.create!(student:, content: "Hidden reply after reassignment")
    [ hidden_post, hidden_reply ].each do |target|
      Classrooms::ModerateContent.new(target, actor: admin, operation: "hide", public_reason: "other").call!
    end
    classroom.update_columns(teacher_id: replacing_teacher.id)

    sign_in teacher
    get teacher_path, params: { content_q: hidden_post.content }
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    get classroom_jjaek_path(classroom, hidden_post, comments: "1")
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include(hidden_post.content, hidden_reply.content)

    sign_in replacing_teacher
    get teacher_path, params: { content_q: hidden_reply.content, content_status: "hidden" }
    expect(thread_ids).to eq([ hidden_post.id ])
    expect(page.text).to include(hidden_post.content, hidden_reply.content)
    get classroom_jjaek_path(classroom, hidden_post, comments: "1")
    expect(response).to have_http_status(:ok)
    expect(page.text).to include(hidden_post.content, hidden_reply.content)
  end

  it "filters by target type and status, searches names or text, and orders by the latest activity in each thread" do
    old_post = classroom.classroom_jjaeks.create!(student:, content: "First public post", created_at: 3.days.ago)
    recent_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Second public post", created_at: 2.days.ago)
    recent_comment = old_post.comments.create!(user: teacher, content: "New public reply", created_at: 1.day.ago)
    Classrooms::ModerateContent.new(recent_post, actor: admin, operation: "hide", public_reason: "other").call!
    deleted_post = classroom.classroom_jjaeks.create!(student:, content: "Removed text", created_at: 4.days.ago)
    retained_comment = deleted_post.comments.create!(user: teacher, content: "Retained reply", created_at: 4.days.ago)
    deleted_post.remove!
    sign_in teacher

    get teacher_path, params: { content_status: "active" }
    expect(thread_ids).to eq([ old_post.id, deleted_post.id ])
    get teacher_path, params: { content_status: "active", content_sort: "oldest" }
    expect(thread_ids).to eq([ deleted_post.id, old_post.id ])
    get teacher_path, params: { content: "jjaeks", content_status: "active", content_q: student.name }
    expect(row_ids).to eq([ "classroom_content_classroom_jjaek_#{old_post.id}" ])
    get teacher_path, params: { content: "comments", content_q: "New public reply" }
    expect(row_ids).to eq([ "classroom_content_classroom_comment_#{recent_comment.id}" ])
    expect(page.css("[data-thread-id], [data-thread-connector], [data-thread-reply]")).to be_empty
    get teacher_path, params: { content_status: "hidden" }
    expect(thread_ids).to eq([ recent_post.id ])
    get teacher_path, params: { content_status: "deleted" }
    expect(thread_ids).to eq([ deleted_post.id ])
    expect(page.text).to include("Retained reply", I18n.t("content_inventory.deleted"))
    expect(page.text).not_to include("Removed text")
    get teacher_path, params: { content_status: "deleted", content_q: "Removed text" }
    expect(thread_ids).to be_empty

    get teacher_path, params: { content_q: teacher.email }
    expect(thread_ids).to be_empty
    sign_in admin
    get admin_path, params: { content: "comments", content_q: teacher.email }
    expect(row_ids).to eq([ recent_comment, retained_comment ].map { |comment| "classroom_content_classroom_comment_#{comment.id}" })
  end

  it "uses the admin page size and preserves inventory filters in both directions" do
    31.times { |i| classroom.classroom_jjaeks.create!(student:, content: "Public reading #{i}") }
    sign_in admin
    inventory_filters = { q: "Reading", sort: "name", status: "active", per_page: "50", page: "1" }
    get admin_classrooms_path, params: inventory_filters
    expected_activity_path = content_admin_classroom_path(classroom, inventory: inventory_filters)
    expect(page.css("a[href='#{expected_activity_path}']").size).to eq(2)

    get expected_activity_path
    expect(thread_ids.size).to eq(30)
    expect(page.at_css("#admin_classroom_identity h1 a[href='#{classroom_path(classroom)}']").text).to eq(classroom.name)
    next_path = page.at_css("a[href*='all_page=2']")["href"]
    get next_path
    expect(thread_ids.size).to eq(1)
    expect(page.at_css("a[data-back-link][href='#{admin_classrooms_path(inventory_filters)}']")).to be_present

    activity_filters = { content: "jjaeks", per_page: "100", content_q: "reading", content_status: "active", content_sort: "oldest", all_page: "2", inventory: inventory_filters }
    get admin_path, params: activity_filters
    expect(row_ids.size).to eq(31)
    detail_path = page.at_css("#admin_classroom_identity [data-field='title-actions'] a[href^='#{admin_classroom_path(classroom)}?']")["href"]
    reset_link = page.css("#classroom_content_controls a").find { |link| link.text.strip == I18n.t("content_inventory.filters.reset") }
    expect(reset_link["href"]).to eq(content_admin_classroom_path(classroom, content: "jjaeks", per_page: "100", inventory: inventory_filters))
    get reset_link["href"]
    expect(row_ids.size).to eq(31)
    expect(page.at_css("select[name='per_page'] option[selected]")["value"]).to eq("100")
    expect(page.at_css("input[name='content_q']")["value"]).to be_blank
    expect(page.at_css("a[data-back-link]")["href"]).to eq(admin_classrooms_path(inventory_filters))

    get detail_path
    expect(page.at_css("#admin_classroom_identity a[href='#{content_admin_classroom_path(classroom, activity_filters)}']")).to be_present
  end

  it "paginates individual comments by their own timestamps and breaks timestamp ties by ID" do
    root = classroom.classroom_jjaeks.create!(student:, content: "First parent")
    other_root = classroom.classroom_jjaeks.create!(student:, content: "Second parent", created_at: 2.days.ago)
    stamp = 1.day.ago.change(usec: 0)
    comments = 31.times.map do |index|
      parent = index.even? ? root : other_root
      parent.comments.create!(student:, content: "Comment page match #{index}", created_at: stamp)
    end
    root.comments.create!(student:, content: "Unmatched newer reply")
    private_post = classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private parent")
    private_post.comments.create!(user: teacher, content: "Comment page match private")
    sign_in admin

    { "recent" => comments.reverse, "oldest" => comments }.each do |sort, ordered|
      get admin_path, params: { content: "comments", content_q: "page match", content_sort: sort }
      first_page = row_ids
      expect(first_page.size).to eq(30)
      expect(page.at_css("[data-field='content-count']").text).to eq("댓글 31건")
      expect(page.at_css("#classroom_content_timeline nav").text).to include("댓글 31건 중 1–30")
      get page.at_css("#classroom_content_timeline a[href*='all_page=2']")["href"]
      expect(first_page + row_ids).to eq(ordered.map { |comment| "classroom_content_classroom_comment_#{comment.id}" })
    end
  end

  it "returns hide, restore and cancel to the authorized list with its filters" do
    root = classroom.classroom_jjaeks.create!(student:, content: "Reading to review")
    reply = root.comments.create!(student:, content: "Reading reply to review")
    teacher_filters = { content: "jjaeks", content_q: "Reading", content_status: "active", content_sort: "oldest", all_page: "2" }
    admin_filters = teacher_filters.merge(content: "comments", per_page: "50", inventory: { q: "Classroom", status: "active", page: "2" })

    [ [ teacher, root, teacher_path, teacher_filters, "classroom_content" ],
      [ admin, reply, admin_path, admin_filters, "admin_classroom_content" ] ].each do |actor, target, path, filters, return_to|
      sign_in actor
      list_path = "#{path}?#{filters.to_query}"
      get list_path
      selector = target == root ? "[data-jjaek-moderation-action]" : "[data-comment-moderation-action]"
      target_row = "#classroom_content_#{target.model_name.singular}_#{target.id}"
      get page.at_css("#{target_row} #{selector}")["href"]
      expect(page.css("a[href='#{list_path}']").map(&:text)).to include(I18n.t("jjaeks.moderation.group_admin.cancel"))
      back_label = actor == admin ? "content_inventory.actions.back_to_activity" : "content_inventory.actions.back_to_management"
      expect(page.at_css("a[data-back-link]").text.strip).to eq(I18n.t(back_label))
      form_path = page.at_css("form[action*='/moderation?']")["action"]
      expect(Rack::Utils.parse_nested_query(URI.parse(form_path).query)).to include("return_to" => return_to)
      post form_path, params: { moderation_action: { public_reason: "other" } }
      expect(response).to redirect_to(list_path)
      expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.hidden"))
      expect(target.reload).to be_hidden

      restore_list = "#{path}?#{filters.merge(content_status: 'hidden').to_query}"
      get restore_list
      get page.at_css("#{target_row} #{selector}")["href"]
      expect(page.css("a[href='#{restore_list}']").map(&:text)).to include(I18n.t("jjaeks.moderation.group_admin.cancel"))
      form = page.at_css("form[action*='/moderation?']")
      post form["action"], params: { moderation_action: { public_reason: "Reviewed",
        expected_action_id: form.at_css("input[name='moderation_action[expected_action_id]']")["value"] } }
      expect(response).to redirect_to(restore_list)
      expect(flash[:notice]).to eq(I18n.t("content_inventory.notices.restored"))
      expect(target.reload).not_to be_hidden
    end
  end

  it "falls back to the content detail when the return destination is untrusted or unauthorized" do
    root = classroom.classroom_jjaeks.create!(student:, content: "Moderation target")
    sign_in teacher

    [ "https://example.com/outside", "admin_classroom_content" ].each do |return_to|
      get new_classroom_jjaek_moderation_path(classroom, root), params: { operation: "hide", return_to: }
      expect(response).to have_http_status(:ok)
      expect(page.at_css("a[data-back-link]")["href"]).to eq(classroom_jjaek_path(classroom, root))
      expect(page.at_css("form[action*='/moderation?']")["action"]).to eq(classroom_jjaek_moderation_path(classroom, root, operation: "hide"))
    end
  end

  it "reserves management for the classroom teacher while allowing admin investigation after suspension or closure" do
    student
    outsider = create_user("Other", teacher: true)
    [ teacher_path, admin_path ].each do |path|
      sign_in outsider
      get path
      expect(response).to have_http_status(:not_found)
    end

    sign_in teacher
    get teacher_path
    expect(response).to have_http_status(:ok)

    %i[suspended closed].each do |status|
      classroom.suspend_operation!(actor: admin, reason: "Review") if status == :suspended
      classroom.close_operation!(actor: teacher, reason: "Class ended") if status == :closed
      sign_in teacher
      get teacher_path
      expect(response).to redirect_to(root_path)
      sign_in admin
      get admin_path
      expect(response).to have_http_status(:ok)
      expect(page.at_css("#admin_classroom_identity h1 a[href='#{classroom_path(classroom)}']").text).to eq(classroom.name)
    end

    %i[pending_approval rejected cancelled].each do |status|
      unavailable = Classroom.create!(name: "Unavailable classroom", teacher:, lifecycle_status: status)
      sign_in admin
      get content_admin_classroom_path(unavailable)
      expect(response).to redirect_to(root_path)
      sign_in admin
      get admin_classroom_path(unavailable)
      expect(response).to have_http_status(:ok)
      expect(page.at_css("a[href='#{content_admin_classroom_path(unavailable)}']")).to be_nil
    end
  end
end
