require "rails_helper"

RSpec.describe "Classroom public content moderation", type: :request do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:admin) { create_user("Administrator", global_admin: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading room", lifecycle_status: :active, approved_at: Time.current) }
  let(:author) { classroom.students.create!(name: "Hidden Student", student_number: 1, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074") }
  let(:reader) { classroom.students.create!(name: "Reader", student_number: 2, avatar_key: Student::AVATAR_KEYS.second, student_pin: "0074") }
  let(:jjaek) { classroom.classroom_jjaeks.create!(student: author, content: "Confined text #review") }
  let(:public_book) { Book.create!(title: "Classroom book") }

  def create_user(name, **attributes)
    User.create!(name:, email: "classroom-moderation-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def moderate(target, operation: "hide", expected_action_id: nil, reason: "other", memo: "Internal audit memo")
    path = if target.is_a?(ClassroomComment)
      classroom_jjaek_comment_moderation_path(classroom, target.classroom_jjaek, target, operation:)
    else
      classroom_jjaek_moderation_path(classroom, target, operation:)
    end
    post path, params: { moderation_action: { expected_action_id:, public_reason: reason, internal_note: memo } }
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def sign_in_student(student)
    post public_student_login_path(student_login_token: classroom.student_login_token), params: { student_id: student.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(classroom))
  end

  it "links an administrator to public content while excluding private posts and comments" do
    jjaek.save_with_books!([ public_book ])
    teacher_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Public teacher text")
    private_post = classroom.classroom_jjaeks.create!(student: author, target_user: teacher, content: "Private question")
    private_post.comments.create!(user: teacher, content: "Private answer")
    private_post.save_with_books!([ public_book ])
    library_book = Book.create!(title: "Library-only book")
    author.student_bookshelf_entries.create!(book: library_book)
    entry = author.student_bookshelf_entries.create!(book: public_book)
    sticker = StickerDefinition.create!(key: "classroom-reading-sticker", name: "Reader sticker")
    entry.student_book.update!(status: :reading, sticker_definitions: [ sticker ])
    author.update!(active: false)
    library_path = classroom_student_library_path(classroom, author)
    sign_in admin

    get admin_classroom_path(classroom)
    expect(page.at_css("a[href='#{classroom_path(classroom)}']")).to be_present
    [ classroom_path(classroom), classroom_student_profile_path(classroom, author), classroom_teacher_profile_path(classroom),
      classroom_book_path(classroom, public_book) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(private_post.content, "Private answer")
      expect(page.at_css("#classroom_jjaek_#{private_post.id}")).to be_nil
    end
    expect(page.at_css("#classroom_jjaek_#{jjaek.id}")).to be_present
    expect(page.at_css("#classroom-book-activities")).to be_present
    get library_path
    expect(response).to have_http_status(:ok)
    expect(page.text).to include(library_book.title)
    expect(page.at_css("#library-bookshelves [data-reading-sticker='#{sticker.key}']")).to be_present
    get classroom_jjaek_path(classroom, teacher_post)
    expect(response.body).to include(teacher_post.content)

    [ classroom_jjaek_path(classroom, private_post), classroom_jjaek_comments_path(classroom, private_post) ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
    expect { moderate(private_post) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:not_found)
    expect { moderate(private_post.comments.sole) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:not_found)
    expect { moderate(teacher_post) }.to change(ModerationAction, :count).by(1)
    expect(teacher_post.reload).to be_hidden
  end

  it "excludes private posts before deciding whether the public investigation feed has another page" do
    jjaek
    21.times do |index|
      classroom.classroom_jjaeks.create!(student: author, target_user: teacher, content: "Private conversation #{index}")
    end
    sign_in admin

    get classroom_path(classroom)

    expect(page.css("#feed-items > article").map { |card| card["id"] }).to eq([ "classroom_jjaek_#{jjaek.id}" ])
    expect(page.at_css("#feed-pagination a")).to be_nil
    expect(response.body).not_to include("Private conversation")
  end

  it "blocks administrator participation and lets administrators act in suspended and closed classrooms" do
    post_path = classroom_jjaek_path(classroom, jjaek)
    comment = jjaek.comments.create!(user: teacher, content: "Teacher response")
    sign_in admin

    expect {
      post classroom_jjaeks_path(classroom), params: { classroom_jjaek: { content: "Impersonation" } }
      expect(response).to have_http_status(:forbidden)
      post classroom_jjaek_comments_path(classroom, jjaek), params: { classroom_comment: { content: "New comment" } }
      expect(response).to have_http_status(:forbidden)
      post classroom_jjaek_like_path(classroom, jjaek)
      expect(response).to have_http_status(:forbidden)
      patch post_path, params: { classroom_jjaek: { content: "Overwrite", edit_version: 0 } }
      expect(response).to have_http_status(:forbidden)
      delete post_path
      expect(response).to have_http_status(:forbidden)
    }.not_to change { [ ClassroomJjaek.count, ClassroomComment.count, ClassroomLike.count, jjaek.reload.content ] }

    classroom.suspend_operation!(actor: admin, reason: "Review")
    get classroom_jjaek_path(classroom, jjaek, comments: "1")
    expect(response.body).to include(comment.content)
    expect { moderate(comment) }.to change(ModerationAction, :count).by(1)
    hide = comment.moderation_actions.sole
    expect(hide).to have_attributes(actor: admin, moderation_authority: "platform")
    expect(comment.reload).to be_hidden
    expect(jjaek.reload).not_to be_hidden

    classroom.close_operation!(actor: teacher, reason: "Term ended")
    get classroom_path(classroom)
    expect(response).to have_http_status(:ok)
    expect { moderate(comment, operation: "restore", expected_action_id: hide.id, reason: "Reviewed") }.to change(ModerationAction, :count).by(1)
    expect(comment.reload).not_to be_hidden
  end

  it "limits the teacher to the current running classroom and keeps audit attribution across moderator roles" do
    own_comment = jjaek.comments.create!(user: teacher, content: "Own response")
    author.update!(active: false)
    other = Classroom.create!(teacher:, name: "Other room", lifecycle_status: :active, approved_at: Time.current)
    sign_in teacher

    post classroom_jjaek_moderation_path(other, jjaek, operation: "hide"), params: { moderation_action: { public_reason: "other" } }
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    expect { moderate(own_comment) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:forbidden)
    get new_classroom_jjaek_moderation_path(classroom, jjaek, operation: "hide")
    expect(page.at_css("form[action='#{classroom_jjaek_moderation_path(classroom, jjaek, operation: "hide")}']")).to be_present
    expect { moderate(jjaek) }.to change(ModerationAction, :count).by(1).and change(Notification, :count).by(1)
    hide = jjaek.moderation_actions.sole
    expect(hide).to have_attributes(actor: teacher, moderation_authority: "classroom")
    expect(Notification.where(notifiable: hide).sole).to have_attributes(
      action: "classroom_jjaek_hidden", actor: teacher, recipient_student: author, recipient: nil
    )
    expect(jjaek.reload).to be_hidden

    sign_in admin
    expect { moderate(jjaek, operation: "restore", expected_action_id: hide.id, reason: "Reviewed", memo: "Platform-only memo") }
      .to change(ModerationAction, :count).by(1)
    restoration = jjaek.moderation_actions.action_type_restore.sole
    get classroom_jjaek_path(classroom, jjaek)
    expect(response.body).to include("Internal audit memo", "Platform-only memo")
    moderate(jjaek, expected_action_id: restoration.id, memo: "Platform hide memo")
    platform_hide = ModerationAction.current_hide_for(jjaek)

    sign_in teacher
    get classroom_jjaek_path(classroom, jjaek)
    expect(response).to have_http_status(:ok)
    card = page.at_css("#classroom_jjaek_#{jjaek.id}")
    expect(card.text).to include(I18n.t("classroom_feed.moderation.hidden_jjaek_by_platform"))
    expect(card.text).to include(jjaek.content)
    expect(response.body).to include("Internal audit memo")
    expect(response.body).not_to include("Platform-only memo", "Platform hide memo")
    expect { moderate(jjaek, operation: "restore", expected_action_id: platform_hide.id) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:forbidden)

    classroom.suspend_operation!(actor: admin, reason: "Review")
    expect { moderate(jjaek, operation: "restore", expected_action_id: platform_hide.id) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:not_found)

    classroom.close_operation!(actor: teacher, reason: "Term ended")
    get classroom_jjaek_path(classroom, jjaek)
    expect(response).to have_http_status(:ok)
    expect { moderate(jjaek, operation: "restore", expected_action_id: platform_hide.id) }.not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:forbidden)
  end

  it "lets the teacher read platform-hidden originals in feeds and comment panels without applying platform actions" do
    jjaek.save_with_books!([ public_book ])
    platform_reply = jjaek.comments.create!(student: author, content: "Platform-moderated reply")
    classroom_reply = jjaek.comments.create!(student: reader, content: "Classroom-moderated reply")
    Classrooms::ModerateContent.new(classroom_reply, actor: teacher, operation: "hide", public_reason: "other", internal_note: "Classroom reply memo").call!
    [ jjaek, platform_reply ].each do |target|
      Classrooms::ModerateContent.new(target, actor: admin, operation: "hide", public_reason: "other", internal_note: "Platform-only reply or parent").call!
    end
    sign_in teacher

    [ classroom_path(classroom), classroom_student_profile_path(classroom, author), classroom_book_path(classroom, public_book) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      card = page.at_css("#classroom_jjaek_#{jjaek.id}")
      expect(card.text).to include(jjaek.content.split(" #").first, author.name, public_book.title, I18n.t("classroom_feed.moderation.hidden_jjaek_by_platform"))
      expect(card.to_html).not_to include("Platform-only reply or parent")
    end

    get classroom_jjaek_comments_path(classroom, jjaek), headers: { "Turbo-Frame" => "comments_classroom_jjaek_#{jjaek.id}" }
    expect(page.text).to include(platform_reply.content, classroom_reply.content, "Classroom reply memo")
    expect(response.body).not_to include("Platform-only reply or parent",
      new_classroom_jjaek_comment_moderation_path(classroom, jjaek, platform_reply, operation: "restore"))
    expect(response.body).to include(new_classroom_jjaek_comment_moderation_path(classroom, jjaek, classroom_reply, operation: "restore"))
    expect { moderate(platform_reply, operation: "restore", expected_action_id: ModerationAction.current_hide_for(platform_reply).id) }
      .not_to change(ModerationAction, :count)
    expect(response).to have_http_status(:forbidden)

    sign_in_student(reader)
    get classroom_jjaek_path(classroom, jjaek, comments: "1")
    parent_card = page.at_css("#classroom_jjaek_#{jjaek.id}")
    expect(parent_card.text).to include(I18n.t("classroom_feed.moderation.hidden_jjaek_by_platform"))
    expect(parent_card.to_html).not_to include(jjaek.content.split(" #").first, public_book.title)
    expect(page.at_css("#classroom_comment_#{platform_reply.id}").to_html).not_to include(platform_reply.content, author.name)
    expect(response.body).to include(classroom_reply.content)
    expect(response.body).not_to include("Platform-only reply or parent", "Classroom reply memo")
  end

  %w[jjaek comment].each do |kind|
    it "shows the persisted #{kind} state after hide and restore and on a fresh request" do
      target = kind == "comment" ? jjaek.comments.create!(student: author, content: "Moderated reply") : jjaek
      detail_path = classroom_jjaek_path(classroom, jjaek, comments: ("1" if kind == "comment"))
      target_selector = "##{ActionView::RecordIdentifier.dom_id(target)}"
      action_selector = "a[data-#{kind}-moderation-action]"
      sign_in teacher

      get detail_path
      hide_path = page.at_css(target_selector).at_css(action_selector)["href"]
      sign_in teacher
      get hide_path
      expect(response).to have_http_status(:ok)
      reasons = page.css("select[name='moderation_action[public_reason]'] option").map { |option| option["value"] }.reject(&:blank?)
      expect(reasons).to eq(%w[inappropriate_content personal_information service_disruption other])
      expect(page.at_css("input[type='submit'].ui-button-warning")).to be_present
      sign_in teacher
      expect { moderate(target, reason: "spam_advertising") }.not_to change(ModerationAction, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(target.reload.hidden_at).to be_nil

      sign_in teacher
      moderate(target)
      expect(response).to have_http_status(:see_other)
      expect(target.reload.hidden_at).to be_present
      hide = target.moderation_actions.sole
      expect(ModerationAction.current_hide_for(target)).to eq(hide)

      [ -> { follow_redirect! }, -> { get detail_path } ].each do |visit|
        sign_in teacher
        visit.call
        expect(response).to have_http_status(:ok)
        card = page.at_css(target_selector)
        expect(card["class"].split).to include("bg-red-50/60")
        expect(card.at_css("[data-hidden-content]").text.squish).to include(
          I18n.t("classroom_feed.moderation.hidden_#{kind}_by_teacher"), I18n.t("jjaeks.moderation.reasons.other")
        )
        expect(card.at_css("#{action_selector}.ui-button-warning").text.squish).to eq(I18n.t("admin.jjaeks.actions.restore"))
        expect(card.at_css("a[href='#{hide_path}']")).to be_nil
      end

      restore_path = page.at_css(target_selector).at_css(action_selector)["href"]
      sign_in teacher
      get restore_path
      expect(page.at_css("[data-current-hide-action-id='#{hide.id}']")).to be_present
      expect(page.at_css("textarea[name='moderation_action[public_reason]']")).to be_present
      sign_in teacher
      moderate(target, operation: "restore", expected_action_id: hide.id, reason: "Reviewed")
      expect(response).to have_http_status(:see_other)
      expect(target.reload.hidden_at).to be_nil
      expect(ModerationAction.current_hide_for(target)).to be_nil

      [ -> { follow_redirect! }, -> { get detail_path } ].each do |visit|
        sign_in teacher
        visit.call
        expect(response).to have_http_status(:ok)
        card = page.at_css(target_selector)
        expect(card["class"].split).not_to include("bg-red-50/60")
        expect(card.at_css("[data-hidden-content]")).to be_nil
        expect(card.at_css(action_selector)["href"]).to eq(hide_path)
        expect(card.at_css("[data-moderation-action-id='#{hide.id}']")).to be_present
      end
    end
  end

  it "preserves the label and restoration of a classroom hide saved with the former spam reason" do
    sign_in teacher
    moderate(jjaek)
    hide = jjaek.moderation_actions.sole
    ModerationAction.where(id: hide.id).update_all(public_reason: "spam_advertising")

    sign_in teacher
    get classroom_jjaek_path(classroom, jjaek)
    expect(page.at_css("[data-hidden-content]").text).to include(I18n.t("jjaeks.moderation.reasons.spam_advertising"))

    sign_in teacher
    moderate(jjaek, operation: "restore", expected_action_id: hide.id, reason: "Reviewed")
    expect(response).to have_http_status(:see_other)
    expect(jjaek.reload).not_to be_hidden
    expect(hide.reload.public_reason).to eq("spam_advertising")
  end

  it "shows students placeholders and existing reactions without leaking hidden authors or text" do
    jjaek.save_with_books!([ public_book ])
    hidden_reply = jjaek.comments.create!(student: author, content: "Hidden reply text")
    visible_reply = jjaek.comments.create!(student: reader, content: "Existing public reply")
    jjaek.likes.create!(student: reader)
    sign_in teacher
    moderate(jjaek)
    moderate(hidden_reply)

    sign_in_student(reader)
    [ classroom_path(classroom), classroom_student_profile_path(classroom, author), classroom_book_path(classroom, public_book) ].each do |path|
      get path
      card = page.at_css("#classroom_jjaek_#{jjaek.id}")
      expect(card.text).to include("담당 교사에 의해 숨겨진 짹입니다.", "기타")
      expect(card.to_html).not_to include(jjaek.content, author.name, author.avatar_key, public_book.title, "Internal audit memo")
      expect(card.at_css("#comment_count_classroom_jjaek_#{jjaek.id}").text).to include("2")
      expect(card.at_css("form[action='#{classroom_jjaek_like_path(classroom, jjaek)}']")).to be_nil
    end
    get classroom_path(classroom, tag: "review")
    expect(page.at_css("#classroom_jjaek_#{jjaek.id}")).to be_nil
    get classroom_jjaek_path(classroom, jjaek, comments: "1")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(visible_reply.content, "담당 교사에 의해 숨겨진 댓글입니다.")
    expect(response.body).not_to include(hidden_reply.content)

    get classroom_jjaek_comments_path(classroom, jjaek), headers: { "Turbo-Frame" => "comments_classroom_jjaek_#{jjaek.id}" }
    expect(response.body).to include(visible_reply.content, "담당 교사에 의해 숨겨진 댓글입니다.")
    expect(response.body).not_to include(hidden_reply.content, author.name, "Internal audit memo")
    expect { delete classroom_jjaek_like_path(classroom, jjaek) }.not_to change(jjaek.likes, :count)
    expect(response).to have_http_status(:forbidden)
    expect { post classroom_jjaek_comments_path(classroom, jjaek), params: { classroom_comment: { content: "Late reply" } } }
      .not_to change(jjaek.comments, :count)
    expect(response).to have_http_status(:forbidden)
    reply_path = classroom_jjaek_comment_path(classroom, jjaek, visible_reply)
    patch reply_path, params: { classroom_comment: { content: "Overwrite", edit_version: 0 } }
    expect(response).to have_http_status(:forbidden)
    expect { delete reply_path }.to change(jjaek.comments, :count).by(-1)

    sign_in_student(author)
    get classroom_jjaek_path(classroom, jjaek, comments: "1")
    expect(response.body).to include(jjaek.content.split(" #").first, hidden_reply.content)
    expect(response.body).not_to include("Internal audit memo", new_classroom_jjaek_moderation_path(classroom, jjaek, operation: "restore"))
  end
end
