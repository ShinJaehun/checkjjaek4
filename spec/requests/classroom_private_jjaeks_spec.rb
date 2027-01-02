require "rails_helper"

RSpec.describe "Private classroom Jjaeks and student profiles", type: :request do
  let(:teacher) { create_user("Teacher", teacher: true) }
  let(:replacement) { create_user("Replacement", teacher: true) }
  let(:admin) { create_user("Admin", global_admin: true) }
  let(:classroom) { create_classroom(teacher) }
  let(:student) { create_student(classroom, 1, "Reader") }
  let(:peer) { create_student(classroom, 2, "Classmate") }
  let(:other_classroom) { create_classroom(replacement) }
  let(:outsider) { create_student(other_classroom, 1, "Other classroom reader") }
  let(:profile_path) { classroom_student_profile_path(classroom, student) }
  let(:teacher_profile_path) { classroom_teacher_profile_path(classroom) }
  let(:teacher_publish_path) { classroom_teacher_profile_jjaeks_path(classroom) }
  let(:student_publish_path) { classroom_student_profile_jjaeks_path(classroom, student) }
  let(:student_post) { classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Personal question #personal") }
  let(:teacher_post) { classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Personal answer #personal") }

  def create_user(name, **attributes)
    User.create!(name:, email: "private-classroom-#{name.downcase}@example.com", password: "password123!", **attributes)
  end

  def create_classroom(teacher)
    Classroom.create!(teacher:, name: "#{teacher.name}'s classroom", description: "Read together",
                      lifecycle_status: :active, approved_at: Time.current)
  end

  def create_student(classroom, number, name)
    classroom.students.create!(name:, student_number: number, avatar_key: Student::AVATAR_KEYS.first, student_pin: "0074")
  end

  def login_student(reader)
    post public_student_login_path(student_login_token: reader.classroom.student_login_token),
         params: { student_id: reader.id, student_pin: "0074" }
    expect(response).to redirect_to(classroom_path(reader.classroom))
  end

  def publish(path = classroom_jjaeks_path(classroom), content: "New post", selected_books: [], headers: {}, **attributes)
    if path.in?([ teacher_publish_path, student_publish_path ])
      attributes = { teacher_assignment_version: classroom.teacher_assignment_version }.merge(attributes)
    end
    post path, headers:,
         params: { classroom_jjaek: { content:, **attributes }, selected_books: [ "", *selected_books ] }
  end

  def transfer_to(target)
    request = Classrooms::RequestTransfer.new(classroom, actor: classroom.teacher, target_teacher: target,
      expected_teacher_id: classroom.teacher_id, expected_teacher_assignment_version: classroom.teacher_assignment_version).call!
    Classrooms::Transfer.new(request, actor: target).call!
    classroom.reload
  end

  def composer_for(path)
    Nokogiri::HTML(response.body).at_css("form[action='#{path}']")
  end

  def feed_ids
    Nokogiri::HTML(response.body).css("article[id^='classroom_jjaek_']").map { |card| card["id"] }
  end

  it "posts privately at the recipient's profile in both directions and publishes only public posts from the feed" do
    login_student(student)
    get classroom_path(classroom)
    public_form = composer_for(classroom_jjaeks_path(classroom))
    expect(public_form).to be_present
    expect(public_form.css("select, [name='classroom_jjaek[target_user_id]'], [name='classroom_jjaek[target_student_id]']")).to be_empty
    [ { target_student_id: peer.id }, { target_student_id: student.id }, { target_user_id: replacement.id },
      { target_user_id: teacher.id, target_student_id: student.id } ].each do |target|
      expect { publish(**target) }.not_to change(ClassroomJjaek, :count)
      expect(response).to have_http_status(:unprocessable_content)
    end
    spoofed_path = classroom_jjaeks_path(classroom, recipient_profile: "teacher")
    expect { publish(spoofed_path) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect { publish }.not_to change(Notification, :count)
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom.classroom_jjaeks.public_posts.sole.author).to eq(student)

    get teacher_profile_path
    expect(composer_for(teacher_publish_path)).to be_present
    expect(response.body).to include(I18n.t("classroom_feed.private_recipient", name: teacher.name))
    expect { publish(teacher_publish_path, target_user_id: teacher.id) }.to change(Notification, :count).by(1)
    sent = classroom.classroom_jjaeks.find_by!(student:, target_user: teacher)
    expect(response).to redirect_to(teacher_profile_path)
    expect(Notification.find_by!(notifiable: sent)).to have_attributes(
      recipient: teacher, actor_student: student, action: "classroom_private_jjaek_created"
    )
    follow_redirect!
    expect(feed_ids).to eq([ "classroom_jjaek_#{sent.id}" ])

    sign_in teacher
    get profile_path
    expect(composer_for(student_publish_path)).to be_present
    expect(response.body).to include(I18n.t("classroom_feed.private_recipient", name: student.name))
    book = Book.create!(title: "Suggested reading")
    expect { publish(student_publish_path, selected_books: [ book.id ]) }.to change(Notification, :count).by(1)
    received = classroom.classroom_jjaeks.find_by!(user: teacher, target_student: student)
    expect(response).to redirect_to(profile_path)
    expect(received.attached_books).to eq([ book ])
    expect(Notification.find_by!(notifiable: received)).to have_attributes(
      recipient_student: student, actor: teacher, action: "classroom_private_jjaek_created"
    )
    follow_redirect!
    expect(feed_ids).to include("classroom_jjaek_#{received.id}")
    get classroom_path(classroom)
    expect(composer_for(classroom_jjaeks_path(classroom))).to be_present
    expect { publish }.not_to change(Notification, :count)
    expect(response).to redirect_to(classroom_path(classroom))
    expect(classroom.classroom_jjaeks.public_posts.map(&:author)).to contain_exactly(student, teacher)
  end

  it "rejects wrong profile entry points, forged recipient fields, and a stale teacher form" do
    login_student(student)
    expect { publish(student_publish_path) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:forbidden)
    expect { publish(classroom_student_profile_jjaeks_path(classroom, peer)) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:forbidden)
    [ {}, { target_user_id: replacement.id }, { target_user_id: teacher.id, target_student_id: peer.id } ].each do |fields|
      expect { publish(teacher_publish_path, **fields) }.not_to change { [ ClassroomJjaek.count, Notification.count ] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(composer_for(teacher_publish_path).at_css("input[type='submit'][disabled]")).to be_present
      expect(composer_for(classroom_jjaeks_path(classroom))).to be_nil
    end
    original_teacher_id = teacher.id
    transfer_to(replacement)
    expect { publish(teacher_publish_path, target_user_id: original_teacher_id) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include(I18n.t("classroom_feed.audience_unavailable"), "New post")

    sign_in replacement
    get teacher_profile_path
    expect(response).to have_http_status(:ok)
    expect(composer_for(teacher_publish_path)).to be_nil
    expect { publish(teacher_publish_path, target_user_id: replacement.id) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:forbidden)
    expect { publish(student_publish_path, target_student_id: outsider.id) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).not_to include(outsider.name)
    expect { publish(classroom_student_profile_jjaeks_path(classroom, outsider)) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:not_found)
    expect { publish(target_student_id: student.id) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "keeps HTML and Turbo errors on the private form with the original profile as the return path" do
    login_student(student)
    expect {
      publish(teacher_publish_path, target_user_id: teacher.id, selected_books: [ "invalid" ])
    }.not_to change { [ ClassroomJjaek.count, Notification.count ] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(composer_for(teacher_publish_path).at_css("textarea").text).to include("New post")
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{teacher_profile_path}']")).to be_present
    expect(composer_for(classroom_jjaeks_path(classroom))).to be_nil

    sign_in teacher
    expect {
      publish(student_publish_path, content: "", headers: { "Accept" => "text/vnd.turbo-stream.html" })
    }.not_to change { [ ClassroomJjaek.count, Notification.count ] }
    expect(response).to have_http_status(:unprocessable_content)
    expect(Nokogiri::HTML(response.body).at_css("turbo-stream[action='replace'] form[action='#{student_publish_path}']")).to be_present
    expect(composer_for(classroom_jjaeks_path(classroom))).to be_nil
  end

  it "shows both sides on authorized feeds, searches and the profile, with no private content on a peer's pages" do
    student_post
    teacher_post
    public_post = classroom.classroom_jjaeks.create!(student:, content: "Shared reading")
    related_book = Book.create!(title: "Private attachment title")
    teacher_post.save_with_books!([ related_book ])
    teacher_post.comments.create!(student:, content: "Private response")
    classroom.classroom_jjaeks.create!(student: peer, target_user: teacher, content: "Peer conversation")

    sign_in teacher
    get classrooms_path
    expect(feed_ids).to include("classroom_jjaek_#{student_post.id}", "classroom_jjaek_#{teacher_post.id}")
    get profile_path
    expect(response.body).to include("Personal question", "Personal answer", public_post.content, related_book.title)
    expect(response.body).not_to include("Peer conversation")
    get classroom_students_path(classroom)
    expect(Nokogiri::HTML(response.body).at_css("a[href='#{profile_path}']")).to be_present

    login_student(student)
    get student_profile_path
    expect(response).to redirect_to(profile_path)
    follow_redirect!
    expect(response.body).to include("Personal question", "Personal answer", edit_student_pin_path)
    expect(composer_for(student_publish_path)).to be_nil
    get classroom_path(classroom, tag: "PERSONAL")
    expect(feed_ids).to match_array([ "classroom_jjaek_#{student_post.id}", "classroom_jjaek_#{teacher_post.id}" ])

    login_student(peer)
    [ profile_path, classroom_path(classroom), classroom_path(classroom, tag: "personal") ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Personal question", "Personal answer", related_book.title, "Private response")
    end
    expect(feed_ids).to be_empty
    get profile_path
    expect(feed_ids).to eq([ "classroom_jjaek_#{public_post.id}" ])
    expect(response.body).not_to include(edit_student_pin_path)
    expect(composer_for(student_publish_path)).to be_nil

    [ classroom_jjaek_path(classroom, teacher_post, comments: "1"),
      classroom_jjaek_comments_path(classroom, teacher_post), edit_classroom_jjaek_path(classroom, teacher_post),
      classroom_book_selection_path(classroom, jjaek_id: teacher_post.id) ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
    expect {
      post classroom_jjaek_comments_path(classroom, teacher_post), params: { classroom_comment: { content: "Intrusion" } }
      expect(response).to have_http_status(:not_found)
      post classroom_jjaek_like_path(classroom, teacher_post)
      expect(response).to have_http_status(:not_found)
    }.not_to change { [ ClassroomComment.count, ClassroomLike.count, Notification.count ] }

    [ replacement, create_user("Ordinary") ].each do |actor|
      sign_in actor
      get profile_path
      expect(response).to have_http_status(:not_found)
    end
    sign_in admin
    get profile_path
    expect(feed_ids).to eq([ "classroom_jjaek_#{public_post.id}" ])
    expect(response.body).not_to include("Personal question", "Personal answer", related_book.title, "Private response")
    login_student(outsider)
    get profile_path
    expect(response).to have_http_status(:not_found)
  end

  it "shows only the current teacher's public posts and each viewer's authorized conversations on the teacher profile" do
    public_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher announcement")
    classroom.classroom_jjaeks.create!(student:, content: "Student public entry")
    peer_post = classroom.classroom_jjaeks.create!(student: peer, target_user: teacher, content: "Peer conversation")
    create_classroom(teacher).classroom_jjaeks.create!(user: teacher, content: "Teacher's other classroom")
    teacher.jjaeks.create!(content: "Outside the classroom")
    student_post
    teacher_post

    sign_in teacher
    get teacher_profile_path
    expect(response).to have_http_status(:ok)
    expect(feed_ids).to match_array([ public_post, student_post, teacher_post, peer_post ].map { |post| "classroom_jjaek_#{post.id}" })
    expect(composer_for(teacher_publish_path)).to be_nil

    login_student(student)
    get teacher_profile_path
    expect(feed_ids).to match_array([ public_post, student_post, teacher_post ].map { |post| "classroom_jjaek_#{post.id}" })
    expect(response.body).not_to include("Peer conversation", "Student public entry", "Teacher's other classroom", "Outside the classroom")
    card = Nokogiri::HTML(response.body).at_css("#classroom_jjaek_#{student_post.id}")
    expect(card.text).to include(I18n.t("jjaeks.labels.profile_conversation", name: teacher.name))

    login_student(peer)
    get teacher_profile_path
    expect(feed_ids).to match_array([ public_post, peer_post ].map { |post| "classroom_jjaek_#{post.id}" })
    get classroom_jjaek_path(classroom, student_post)
    expect(response).to have_http_status(:not_found)

    [ replacement, create_user("Ordinary") ].each do |actor|
      sign_in actor
      get teacher_profile_path
      expect(response).to have_http_status(:not_found)
    end
    sign_in admin
    get teacher_profile_path
    expect(feed_ids).to eq([ "classroom_jjaek_#{public_post.id}" ])
    expect(response.body).not_to include("Personal question", "Personal answer", "Peer conversation")
    login_student(outsider)
    get teacher_profile_path
    expect(response).to have_http_status(:not_found)
  end

  it "links current teachers by name and thumbnail from the classroom title, cards and comments" do
    parent = teacher_post
    comment = parent.comments.create!(user: teacher, content: "Teacher comment")
    login_student(student)

    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)
    identity = page.at_css("main h1").ancestors("section").first
    teacher_link = identity.at_css("a[href='#{teacher_profile_path}']")
    expect(teacher_link.text).to include(teacher.name)
    expect(teacher_link.at_css("img")).to be_present
    card = page.at_css("article#classroom_jjaek_#{parent.id}")
    expect(card.at_css("a[href='#{teacher_profile_path}'] img")).to be_present
    expect(card.css("a[href='#{teacher_profile_path}']").map(&:text)).to include(a_string_including(teacher.name))
    expect(card.at_css("a[href='#{profile_path}'] img")).to be_present
    expect(card.at_css("a[href='#{user_path(teacher)}']")).to be_nil

    get classroom_jjaek_path(classroom, parent, comments: "1")
    page = Nokogiri::HTML(response.body)
    comment_card = page.at_css("#classroom_comment_#{comment.id}")
    teacher_link = comment_card.at_css("a[href='#{teacher_profile_path}']")
    expect(teacher_link.text).to include(teacher.name)
    expect(teacher_link.at_css("img")).to be_present
  end

  it "shows the public classroom header and links the author and classroom name" do
    public_post = classroom.classroom_jjaeks.create!(student:, content: "Shared entry")
    login_student(student)
    get classroom_path(classroom)

    card = Nokogiri::HTML(response.body).at_css("article#classroom_jjaek_#{public_post.id}")
    classroom_link = card.at_css("a[href='#{classroom_path(classroom)}']")
    header = classroom_link.parent
    badge = I18n.t("classroom_feed.classroom_badge")
    expect(header.text.squish).to eq(
      I18n.t("classroom_feed.public_header_html", author_name: student.name, classroom_name: "#{badge} #{classroom.name}")
    )
    expect(classroom_link.text).to eq(classroom.name)
    expect(header.at_css("span").text).to eq(badge)
    expect(header.at_css("a[href='#{profile_path}']").text).to eq(student.name)
  end

  it "links both participants and shows the other participant in the private visibility line" do
    sent = student_post
    received = teacher_post
    login_student(student)
    get classroom_path(classroom)
    page = Nokogiri::HTML(response.body)

    [ [ sent, profile_path, teacher_profile_path ], [ received, teacher_profile_path, profile_path ] ].each do |record, author_path, recipient_path|
      card = page.at_css("article#classroom_jjaek_#{record.id}")
      author_link = card.css("a[href='#{author_path}']").find { |link| link.text == record.author.name }
      expect(author_link).to be_present
      expect(author_link.parent.text.squish).to eq(
        I18n.t("classroom_feed.private_header_html", author_name: record.author.name,
          classroom_name: "#{I18n.t('classroom_feed.classroom_badge')} #{classroom.name}", recipient_name: record.recipient.name)
      )
      expect(author_link.parent.at_css("a[href='#{classroom_path(classroom)}']").text).to eq(classroom.name)
      recipient_link = author_link.parent.at_css("a[href='#{recipient_path}']")
      expect(recipient_link.text).to eq(record.recipient.name)
      expect(recipient_link.at_css("img")).to be_present
      metadata = card.at_css("time").parent.parent
      expect(metadata.text.squish).to include("· 🔒 #{I18n.t('jjaeks.labels.profile_conversation', name: teacher.name)}")
      expect(metadata.at_css("a[href='#{classroom_path(classroom)}']")).to be_nil
      expect(card.text).not_to include(I18n.t("classroom_feed.private_recipient", name: record.recipient.name))
    end

    sign_in teacher
    get classroom_jjaek_path(classroom, sent)
    detail = Nokogiri::HTML(response.body).at_css("article#classroom_jjaek_#{sent.id}")
    expect(detail.at_css("time").parent.parent.text.squish).to include(I18n.t("jjaeks.labels.profile_conversation", name: student.name))
  end

  it "limits both pages of the teacher profile to posts the viewing student can read" do
    public_posts = Array.new(21) do |index|
      classroom.classroom_jjaeks.create!(user: teacher, content: "Teacher entry #{index}")
    end
    22.times do
      classroom.classroom_jjaeks.create!(student: peer, target_user: teacher, content: "Peer private entry")
    end

    login_student(student)
    get teacher_profile_path
    expect(feed_ids).to eq(public_posts.reverse.first(20).map { |post| "classroom_jjaek_#{post.id}" })
    next_url = Nokogiri::HTML(response.body).at_css("#feed-pagination a")["href"]
    get next_url, headers: { "X-Feed-Pagination" => "true", "Accept" => "text/vnd.turbo-stream.html" }
    expect(feed_ids).to eq([ "classroom_jjaek_#{public_posts.first.id}" ])
    expect(response.body).not_to include("Peer private entry")
  end

  it "restricts private reads to the current teacher's assignment even when that teacher returns" do
    first_assignment = [ student_post, teacher_post ]
    first_ids = first_assignment.map(&:id)
    public_post = classroom.classroom_jjaeks.create!(user: teacher, content: "Public classroom reading")
    readable_ids = ->(actor) { ClassroomJjaekPolicy::Scope.new(actor, classroom.classroom_jjaeks).resolve.ids }

    sign_in teacher
    expect(readable_ids.call(teacher)).to contain_exactly(*first_ids, public_post.id)
    get classroom_jjaek_path(classroom, student_post)
    expect(response).to have_http_status(:ok)

    transfer_to(replacement)
    expect(readable_ids.call(teacher)).to be_empty
    get classroom_jjaek_path(classroom, teacher_post)
    expect(response).to have_http_status(:not_found)

    sign_in replacement
    second_post = classroom.classroom_jjaeks.create!(student:, target_user: replacement, content: "Second assignment")
    expect(readable_ids.call(replacement)).to contain_exactly(public_post.id, second_post.id)
    get profile_path
    expect(feed_ids).to eq([ "classroom_jjaek_#{second_post.id}" ])
    first_assignment.each do |post|
      get classroom_jjaek_path(classroom, post)
      expect(response).to have_http_status(:not_found)
    end

    transfer_to(teacher)
    sign_in teacher
    current_post = classroom.classroom_jjaeks.create!(user: teacher, target_student: student, content: "Third assignment")
    expect(readable_ids.call(teacher)).to contain_exactly(public_post.id, current_post.id)
    expect(readable_ids.call(student)).to contain_exactly(*first_ids, public_post.id, second_post.id, current_post.id)
    get teacher_profile_path
    expect(feed_ids).to contain_exactly("classroom_jjaek_#{public_post.id}", "classroom_jjaek_#{current_post.id}")
    [ *first_assignment, second_post ].each do |post|
      get classroom_jjaek_path(classroom, post)
      expect(response).to have_http_status(:not_found)
      get classroom_jjaek_comments_path(classroom, post)
      expect(response).to have_http_status(:not_found)
    end
    expect {
      post classroom_jjaek_comments_path(classroom, current_post), params: { classroom_comment: { content: "Current reply" } }
    }.to change { current_post.comments.count }.by(1)

    [ peer, admin ].each do |actor|
      actor.is_a?(Student) ? login_student(actor) : sign_in(actor)
      expect(readable_ids.call(actor)).to eq([ public_post.id ])
      get classroom_jjaek_path(classroom, student_post)
      expect(response).to have_http_status(:not_found)
    end
  end

  it "lets the student read past discussions while keeping their existing session, public discussion, and library usable" do
    sent = student_post
    received = teacher_post
    comment = sent.comments.create!(student:, content: "A preserved private reply")
    like = received.likes.create!(student:)
    public_post = classroom.classroom_jjaeks.create!(student:, content: "A public discussion")
    public_comment = public_post.comments.create!(user: teacher, content: "A preserved public reply")
    book = Book.create!(title: "Book on the student's shelf")
    entry = student.student_bookshelf_entries.create!(book:)
    entry.student_book.update!(status: :reading)
    activity = entry.student_book_activities.sole
    login_student(student)

    transfer_to(replacement)
    [ classroom_path(classroom), profile_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(feed_ids).to contain_exactly(*[ sent, received, public_post ].map { |post| "classroom_jjaek_#{post.id}" })
      past_post = Nokogiri::HTML(response.body).at_css("#classroom_jjaek_#{sent.id}")
      expect(past_post.text).to include(I18n.t("classroom_feed.past_private_read_only"))
      expect(past_post.text).not_to include(I18n.t("jjaeks.labels.profile_conversation", name: teacher.name))
    end
    expect(response.body).to include("student_book_activity_#{activity.id}")
    get classroom_student_library_path(classroom, student)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).text).to include(book.title)
    expect(entry.student_book.reload).to be_reading

    sent_path = classroom_jjaek_path(classroom, sent)
    edit_path = edit_classroom_jjaek_path(classroom, sent)
    comments_path = classroom_jjaek_comments_path(classroom, sent)
    comment_path = classroom_jjaek_comment_path(classroom, sent, comment)
    like_path = classroom_jjaek_like_path(classroom, sent)
    get classroom_jjaek_path(classroom, sent, comments: "1")
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.text).to include(sent.content, comment.content, I18n.t("classroom_feed.past_private_read_only"))
    expect(page.text).not_to include(I18n.t("jjaeks.labels.profile_conversation", name: teacher.name))
    expect(page.css("a[href='#{edit_path}'], form[action='#{sent_path}'], form[action='#{comments_path}'], " \
                    "form[action='#{comment_path}'], form[action='#{like_path}'], [data-action='comment-edit#open']")).to be_empty

    get classroom_jjaek_path(classroom, received)
    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).text).to include(received.content)
    expect(composer_for(classroom_jjaek_like_path(classroom, received))).to be_nil

    get comments_path, headers: { "Turbo-Frame" => "comments_classroom_jjaek_#{sent.id}" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(comment.content)
    [ edit_path, classroom_book_selection_path(classroom, jjaek_id: sent.id) ].each do |path|
      get path
      expect(response).to have_http_status(:forbidden)
    end

    expect {
      patch sent_path, params: { classroom_jjaek: { content: "Changed", edit_version: 0 } }
      expect(response).to have_http_status(:forbidden)
      delete sent_path
      expect(response).to have_http_status(:forbidden)
      post comments_path, params: { classroom_comment: { content: "New reply" } }, headers: { "Accept" => "text/vnd.turbo-stream.html" }
      expect(response).to have_http_status(:forbidden)
      patch comment_path, params: { classroom_comment: { content: "Changed", edit_version: 0 } }
      expect(response).to have_http_status(:forbidden)
      delete comment_path
      expect(response).to have_http_status(:forbidden)
      post like_path
      expect(response).to have_http_status(:forbidden)
      delete classroom_jjaek_like_path(classroom, received)
      expect(response).to have_http_status(:forbidden)
    }.not_to change { [ sent.reload.attributes, comment.reload.attributes, sent.comments.count, sent.likes.count, like.reload.attributes, Notification.count ] }

    get classroom_jjaek_path(classroom, public_post, comments: "1")
    expect(response.body).to include(public_comment.content)
    expect {
      post classroom_jjaek_comments_path(classroom, public_post), params: { classroom_comment: { content: "A new public reply" } }
    }.to change { public_post.comments.count }.by(1)
  end

  it "uses the new recipient after transfer and rejects a private form from a previous period even if the same teacher returns" do
    login_student(student)
    get teacher_profile_path
    field = "input[name='classroom_jjaek[teacher_assignment_version]']"
    old_version = composer_for(teacher_publish_path).at_css(field)["value"]
    expect(old_version).to eq("1")

    transfer_to(replacement)
    get teacher_profile_path
    new_version = composer_for(teacher_publish_path).at_css(field)["value"]
    expect(new_version).to eq("2")
    expect {
      publish(teacher_publish_path, target_user_id: replacement.id, teacher_assignment_version: new_version)
    }.to change(Notification, :count).by(1)
    current_post = classroom.classroom_jjaeks.find_by!(student:, target_user: replacement)
    expect(current_post.teacher_assignment_version).to eq(2)
    expect(Notification.find_by!(notifiable: current_post).recipient).to eq(replacement)

    transfer_to(teacher)
    expect {
      publish(teacher_publish_path, target_user_id: teacher.id, teacher_assignment_version: old_version)
    }.not_to change { [ ClassroomJjaek.count, Notification.count ] }
    expect(response).to have_http_status(:unprocessable_content)

    sign_in teacher
    expect {
      publish(student_publish_path, teacher_assignment_version: old_version)
    }.not_to change { [ ClassroomJjaek.count, Notification.count ] }
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "drops pending private post and comment notifications whose assignment ended before delivery" do
    outgoing = student_post
    incoming = teacher_post
    comment = incoming.comments.create!(user: teacher, content: "Follow-up from the former assignment")
    private_commit_callbacks = []
    allow(ActiveRecord).to receive(:after_all_transactions_commit) { |&callback| private_commit_callbacks << callback }
    Notification.schedule_classroom_private_content(outgoing)
    Notification.schedule_classroom_private_content(comment)
    expect(private_commit_callbacks.size).to eq(2)
    allow(ActiveRecord).to receive(:after_all_transactions_commit).and_call_original

    transfer_to(replacement)
    transfer_to(teacher)

    expect(Notification.pluck(:action, :recipient_id)).to contain_exactly(
      [ "classroom_transfer_requested", replacement.id ], [ "classroom_transfer_completed", teacher.id ],
      [ "classroom_transfer_requested", teacher.id ], [ "classroom_transfer_completed", replacement.id ]
    )
    expect { private_commit_callbacks.each(&:call) }.not_to change(Notification, :count)
    expect(Notification.where(notifiable: [ outgoing, comment ])).to be_empty
  end

  it "filters private posts before the first page and rechecks a borrowed Turbo cursor" do
    older_public = classroom.classroom_jjaeks.create!(student:, content: "Old public")
    22.times do
      classroom.classroom_jjaeks.create!(student:, target_user: teacher, content: "Private entry")
    end
    21.times do |index|
      classroom.classroom_jjaeks.create!(student:, content: "Public entry #{index}")
    end
    sign_in teacher
    get profile_path
    expect(feed_ids.size).to eq(20)
    next_url = Nokogiri::HTML(response.body).at_css("#feed-pagination a")["href"]

    login_student(peer)
    get profile_path
    expect(feed_ids.size).to eq(20)
    get next_url, headers: { "X-Feed-Pagination" => "true", "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:ok)
    expect(feed_ids.size).to eq(2)
    expect(feed_ids).to include("classroom_jjaek_#{older_public.id}")
    expect(response.body).not_to include("Private entry")
  end

  it "rejects audience changes and stale edits while keeping private tombstone interactions scoped" do
    parent = teacher_post
    sign_in teacher
    show_path = classroom_jjaek_path(classroom, parent)
    expect {
      patch show_path, params: { classroom_jjaek: { target_student_id: "", content: "Make public", edit_version: 0 } }
    }.not_to change { parent.reload.attributes }
    expect(response).to have_http_status(:unprocessable_content)
    patch show_path, params: { classroom_jjaek: { content: "Current version", edit_version: 0 } }
    patch show_path, params: { classroom_jjaek: { content: "Stale version", edit_version: 0 } }
    expect(parent.reload).to have_attributes(content: "Current version", target_student_id: student.id, edit_version: 1)

    login_student(student)
    comments_path = classroom_jjaek_comments_path(classroom, parent)
    expect {
      post comments_path, params: { classroom_comment: { content: "Student reply" } }
    }.to change(Notification, :count).by(1)
    comment = parent.comments.sole
    expect(Notification.find_by!(notifiable: comment)).to have_attributes(
      recipient: teacher, actor_student: student, action: "classroom_private_comment_created"
    )
    expect { post classroom_jjaek_like_path(classroom, parent) }.not_to change(Notification, :count)
    sign_in teacher
    expect {
      post comments_path, params: { classroom_comment: { content: "Teacher reply" } }
    }.to change(Notification, :count).by(1)
    teacher_comment = parent.comments.find_by!(user: teacher)
    expect(Notification.find_by!(notifiable: teacher_comment)).to have_attributes(recipient_student: student, actor: teacher)
    get classroom_jjaek_path(classroom, parent, comments: "1")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#classroom_jjaek_#{parent.id} summary").text.strip).to eq(I18n.t("jjaeks.meta.comments", count: 2))
    comment_card = page.at_css("#classroom_comment_#{comment.id}")
    expect(comment_card.at_css("a[href='#{classroom_student_profile_path(classroom, student)}']").text).to include(student.name)
    expect(comment_card.at_css("time")).to be_present
    panel = page.at_css("turbo-frame#comments_classroom_jjaek_#{parent.id}")
    expect(panel.at_css("h2 + button").text.strip).to eq(I18n.t("comments.actions.close_inline"))
    delete show_path
    expect(parent.reload).to be_deleted

    login_student(student)
    post comments_path, params: { classroom_comment: { content: "Late reply" } }
    expect(response).to have_http_status(:forbidden)
    patch classroom_jjaek_comment_path(classroom, parent, comment),
          params: { classroom_comment: { content: "Edited reply", edit_version: 0 } }
    expect(comment.reload.content).to eq("Edited reply")
    delete classroom_jjaek_like_path(classroom, parent)
    expect(parent.likes).to be_empty
  end

  it "makes inactive profiles and private content read-only for the teacher, blocks suspension, and restores eligible student access" do
    parent = teacher_post
    Classrooms::UpdateStudent.new(student, actor: teacher).deactivate!
    login_student(peer)
    get profile_path
    expect(response).to have_http_status(:not_found)
    expect { publish(student_publish_path) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:not_found)

    sign_in teacher
    get profile_path
    expect(response.body).to include("Personal answer")
    expect(composer_for(student_publish_path)).to be_nil
    expect { publish(student_publish_path) }.not_to change(ClassroomJjaek, :count)
    expect(response).to have_http_status(:forbidden)
    delete classroom_jjaek_path(classroom, parent)
    expect(response).to have_http_status(:forbidden)

    Classrooms::UpdateStudent.new(student.reload, actor: teacher).reactivate!
    login_student(student)
    get classroom_jjaek_path(classroom, parent)
    expect(response).to have_http_status(:ok)
    classroom.suspend_operation!(actor: admin, reason: "Review")
    get profile_path
    expect(response).to redirect_to(new_student_session_path)
    post user_session_path, params: { user: { email: teacher.email, password: "password123!" } }
    expect(response).to redirect_to(root_path)
    expect(request.session[:student_authentication]).to be_nil

    get profile_path
    expect(response).to have_http_status(:not_found)
    get teacher_profile_path
    expect(response).to have_http_status(:not_found)
    classroom.close_operation!(actor: teacher, reason: "Term over")
    expect(classroom.reload).to be_inactive
    get profile_path
    expect(response.status).to eq(200), "Redirect: #{response.location}"
    expect(response.body).to include("Personal answer")
    get teacher_profile_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Personal answer")
    expect(composer_for(teacher_publish_path)).to be_nil
    post classroom_jjaek_like_path(classroom, parent)
    expect(response).to have_http_status(:forbidden)
  end

  it "keeps the saved private content when the notification insert fails" do
    sign_in teacher
    allow(Notification).to receive(:notify_once) do
      Notification.insert_all!([ { action: 46, notifiable_type: "ClassroomJjaek", notifiable_id: 1 } ])
    end
    expect(Rails.logger).to receive(:error).with(/Content notification persistence failed action=classroom_private_jjaek_created/)
    expect { publish(student_publish_path) }.to change(ClassroomJjaek, :count).by(1)
    expect(response).to redirect_to(profile_path)
    expect(Notification.classroom_private_jjaek_created).to be_empty
  end
end
