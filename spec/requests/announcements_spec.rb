require "rails_helper"

RSpec.describe "Announcements", type: :request do
  include ActiveJob::TestHelper

  let(:operator) { User.create!(name: "Operator", email: "announcements-operator@example.com", password: "password123!", global_admin: true) }
  let(:club_admin) { User.create!(name: "Club admin", email: "announcements-club-admin@example.com", password: "password123!") }
  let(:reader) { User.create!(name: "Reader", email: "announcements-reader@example.com", password: "password123!") }
  let(:club) { Group.create!(name: "Secret readers", group_admin: club_admin, group_type: :private_group, lifecycle_status: :active) }

  def publish(title, author:, group: nil)
    Announcement.create!(title:, body: "Details for #{title}", author:, group:).tap(&:publish!)
  end

  def listed_titles
    Nokogiri::HTML(response.body).css("article h3").map(&:text)
  end

  it "limits the system management paths to system administrators" do
    sign_in club_admin
    get admin_managed_announcements_path, params: { group_id: club.id }
    expect(response).to redirect_to(root_path)
    post admin_managed_announcements_path, params: { group_id: club.id, announcement: { title: "Forged", body: "Content" } }
    expect(response).to redirect_to(root_path)
    expect(Announcement.count).to eq(0)

    sign_in operator
    get new_admin_managed_announcement_path
    expect(response).to have_http_status(:ok)
    post admin_managed_announcements_path, params: { announcement: { title: "Maintenance", body: "Content", group_id: club.id } }
    announcement = Announcement.sole
    expect(announcement).to have_attributes(group_id: nil, author: operator, status: :draft)
    expect(response).to redirect_to(admin_managed_announcements_path)

    sign_in reader
    get admin_managed_announcement_path(announcement)
    expect(response).to redirect_to(root_path)
    patch publish_admin_managed_announcement_path(announcement)
    expect(response).to redirect_to(root_path)
    expect(announcement.reload).to be_draft

    sign_in operator
    patch publish_admin_managed_announcement_path(announcement), headers: { "Accept" => "text/vnd.turbo-stream.html" }
    expect(response).to have_http_status(:see_other)
    get edit_admin_managed_announcement_path(announcement)
    expect(response).to have_http_status(:ok)
    patch admin_managed_announcement_path(announcement),
          params: { announcement: { title: "Updated maintenance", body: "Content", edit_version: announcement.edit_version } }
    expect(announcement.reload).to have_attributes(title: "Updated maintenance", status: :published)
    patch withdraw_admin_managed_announcement_path(announcement)
    patch publish_admin_managed_announcement_path(announcement)
    expect(announcement.reload).to be_withdrawn
  end

  it "limits club management to the current administrator of the operating club" do
    sign_in club_admin
    post group_managed_announcements_path(club), params: { announcement: { title: "Meeting update", body: "Content" } }
    expect(response).to redirect_to(group_managed_announcements_path(club))
    announcement = Announcement.sole
    expect(announcement).to have_attributes(group: club, author: club_admin, status: :draft)
    patch publish_group_managed_announcement_path(club, announcement)
    get group_managed_announcements_path(club)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(withdraw_group_managed_announcement_path(club, announcement))

    other_club = Group.create!(name: "Other club", group_admin: reader, lifecycle_status: :active)
    sign_in reader
    get group_managed_announcement_path(club, announcement)
    expect(response).to redirect_to(root_path)
    get group_managed_announcement_path(other_club, announcement)
    expect(response).to have_http_status(:not_found)
    post group_managed_announcements_path(club), params: { announcement: { title: "Forged", body: "Content" } }
    expect(response).to redirect_to(root_path)
    patch group_managed_announcement_path(club, announcement), params: { announcement: { title: "Forged", body: "Content" } }
    expect(response).to redirect_to(root_path)
    patch withdraw_group_managed_announcement_path(other_club, announcement)
    expect(response).to have_http_status(:not_found)
    expect(announcement.reload).to have_attributes(title: "Meeting update", status: :published)

    sign_in operator
    get group_managed_announcements_path(club)
    expect(response).to redirect_to(root_path)
    get admin_managed_announcement_path(announcement)
    expect(response).to have_http_status(:not_found)
    club.update!(operation_suspended_at: Time.current)
    sign_in club_admin
    patch withdraw_group_managed_announcement_path(club, announcement)
    expect(response).to redirect_to(root_path)
    expect(announcement.reload).to be_published
  end

  %i[system club].each do |scope|
    it "keeps the latest #{scope} announcement and its first publication audience after a stale edit" do
      group = club if scope == :club
      author = group ? club_admin : operator
      announcement = Announcement.create!(author:, group:, title: "Saved title", body: "Saved body")
      management = group || :admin
      path = polymorphic_path([ management, :managed, announcement ])
      sign_in author

      get edit_polymorphic_path([ management, :managed, announcement ])
      version = Nokogiri::HTML(response.body).at_css("input[name='announcement[edit_version]']")["value"]
      expect { announcement.publish! }.to have_enqueued_job(AnnouncementNotificationJob).with(announcement.id)
      published_at = announcement.reload.published_at
      recipients = announcement.announcement_deliveries.pluck(:recipient_id)
      expect(recipients).to include(author.id)

      patch path, params: { announcement: { title: "Latest title", edit_version: version } }
      expect(response).to have_http_status(:see_other)
      expect(announcement.reload).to have_attributes(title: "Latest title", edit_version: version.to_i + 1)

      expect do
        patch path, params: { announcement: { title: "Stale title", body: "Stale body", edit_version: version } },
              headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
      end.not_to have_enqueued_job(AnnouncementNotificationJob)

      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(path)
      follow_redirect!
      expect(Nokogiri::HTML(response.body).at_css("#flash-messages [role='alert']").text).to include(I18n.t("content_edit.conflict"))
      expect(response.body).to include("Latest title", "Saved body")
      expect(response.body).not_to include("Stale title", "Stale body", 'name="announcement[edit_version]"')
      expect(announcement.reload).to have_attributes(title: "Latest title", body: "Saved body", published_at:)
      expect(announcement.announcement_deliveries.pluck(:recipient_id)).to match_array(recipients)
      expect(Notification.announcement_published.where(notifiable: announcement)).to be_empty
    end

    it "rejects invalid #{scope} edit versions and keeps a current draft after validation fails" do
      group = club if scope == :club
      author = group ? club_admin : operator
      announcement = Announcement.create!(author:, group:, title: "Saved title", body: "Saved body")
      path = polymorphic_path([ group || :admin, :managed, announcement ])
      sign_in author
      version = announcement.edit_version.to_s

      [ nil, {}, { edit_version: "0#{version}" }, { edit_version: [ version ] }, { edit_version: version.to_i + 1 } ].each do |submitted|
        draft = submitted&.merge(title: "Rejected draft")
        patch path, params: { announcement: draft }

        expect(response).to have_http_status(:see_other)
        expect(response).to redirect_to(path)
        expect(flash[:alert]).to eq(I18n.t("content_edit.conflict"))
        expect(announcement.reload).to have_attributes(title: "Saved title", edit_version: version.to_i)
      end

      patch path, params: { announcement: { title: "", body: "Draft to keep", edit_version: version } },
            headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

      expect(response).to have_http_status(:unprocessable_content)
      form = Nokogiri::HTML(response.body).at_css("form[action='#{path}']")
      expect(form.at_css("textarea[name='announcement[body]']").text.strip).to eq("Draft to keep")
      expect(form.at_css("input[name='announcement[edit_version]']")["value"]).to eq(version)
      expect(announcement.reload).to have_attributes(body: "Saved body", edit_version: version.to_i)

      patch path, params: { announcement: { title: "Draft title to keep", body: "", edit_version: version } }

      expect(response).to have_http_status(:unprocessable_content)
      form = Nokogiri::HTML(response.body).at_css("form[action='#{path}']")
      title_field = form.at_css("input[name='announcement[title]']")
      body_field = form.at_css("textarea[name='announcement[body]']")
      expect(title_field["value"]).to eq("Draft title to keep")
      expect(title_field.keys).not_to include("aria-invalid", "aria-describedby")
      expect(body_field.text.strip).to be_empty
      expect(body_field["aria-invalid"]).to eq("true")
      expect(form.css("[id='#{body_field['aria-describedby']}']").map(&:text)).to eq([ I18n.t("errors.messages.blank") ])
    end

    it "creates a #{scope} draft from the list and preserves the form and list on validation errors" do
      group = club if scope == :club
      author = group ? club_admin : operator
      path = group ? group_managed_announcements_path(group) : admin_managed_announcements_path
      new_path = group ? new_group_managed_announcement_path(group) : new_admin_managed_announcement_path
      previous = Announcement.create!(author:, group:, title: "Previous announcement", body: "Earlier details")
      sign_in author

      get new_path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("form[action='#{path}']")).to be_present

      get path
      page = Nokogiri::HTML(response.body)
      form = page.at_css("form[action='#{path}']")
      title_field = form.at_css("input[name='announcement[title]']")
      body_field = form.at_css("textarea[name='announcement[body]']")
      expect(title_field["maxlength"]).to eq("200")
      [ title_field, body_field ].each do |field|
        expect(field.keys).to include("required")
        expect(field.keys).not_to include("aria-invalid", "aria-describedby")
        expect(form.at_css("label[for='#{field['id']}']")).to be_present
      end
      expect(page.at_css("main a[href='#{new_path}']")).to be_nil

      too_long_title = "x" * 201
      body = "Details to keep"
      expect do
        post path, params: { announcement: { title: too_long_title, body: } },
             headers: { "Accept" => "text/vnd.turbo-stream.html" }
      end.not_to change(Announcement, :count)
      expect(response).to have_http_status(:unprocessable_content)
      errored_page = Nokogiri::HTML(response.body)
      form = errored_page.at_css("form[action='#{path}']")
      title_field = form.at_css("input[name='announcement[title]']")
      body_field = form.at_css("textarea[name='announcement[body]']")
      title_error = I18n.t("errors.messages.too_long", count: 200)
      expect(title_field["value"]).to eq(too_long_title)
      expect(title_field["aria-invalid"]).to eq("true")
      expect(form.css("[id='#{title_field['aria-describedby']}']").map(&:text)).to eq([ title_error ])
      expect(body_field.text.strip).to eq(body)
      expect(body_field.keys).not_to include("aria-invalid", "aria-describedby")
      expect(form.previous_element.text).to include(title_error)
      expect(errored_page.at_css("tbody").text).to include(previous.title)
      expect(errored_page.at_css("#managed-announcement-cards").text).to include(previous.title)

      post path, params: { announcement: { title: "New announcement", body: } }
      expect(response).to redirect_to(path)
      expect(flash[:notice]).to eq(I18n.t("announcements.management.created"))
      expect(Announcement.find_by!(title: "New announcement")).to have_attributes(author:, group:, body:, status: :draft)
    end

    it "uses the same #{scope} management details and state-specific actions in the table and cards" do
      group = club if scope == :club
      author = group ? club_admin : operator
      list_path = group ? group_managed_announcements_path(group) : admin_managed_announcements_path
      draft = Announcement.create!(author:, group:, title: "Draft notice", body: "First line\nLast line of draft")
      published = publish("Published notice", author:, group:)
      withdrawn = publish("Withdrawn notice", author:, group:).tap(&:withdraw!)
      sign_in author

      get list_path
      document = Nokogiri::HTML(response.body)
      rows = document.css("tbody tr[id^='managed_row_']")
      cards = document.css("#managed-announcement-cards > li")
      expect(cards.map { |card| card["id"].sub("managed_card_", "managed_row_") }).to eq(rows.map { |row| row["id"] })

      [ draft, published, withdrawn ].each do |announcement|
        row = document.at_css("#managed_row_announcement_#{announcement.id}")
        card = document.at_css("#managed_card_announcement_#{announcement.id}")
        status = I18n.t("announcements.statuses.#{announcement.status}")
        detail_path = group ? group_managed_announcement_path(group, announcement) : admin_managed_announcement_path(announcement)
        edit_path = group ? edit_group_managed_announcement_path(group, announcement) : edit_admin_managed_announcement_path(announcement)
        transition_path = if announcement.draft?
          group ? publish_group_managed_announcement_path(group, announcement) : publish_admin_managed_announcement_path(announcement)
        elsif announcement.published?
          group ? withdraw_group_managed_announcement_path(group, announcement) : withdraw_admin_managed_announcement_path(announcement)
        end

        [ row, card ].each do |entry|
          expect(entry.text).to include(announcement.title, status)
          title_link = entry.at_css("a[href='#{detail_path}']")
          expect(title_link.text).to eq(announcement.title)
          expect(entry.css("a").map { |link| link["href"] }).to eq(announcement.withdrawn? ? [ detail_path ] : [ detail_path, edit_path ])
          if transition_path
            form = entry.at_css("form[action='#{transition_path}']")
            expect(form.at_css("input[name='_method']")["value"]).to eq("patch")
            if announcement.published?
              expect(form["data-turbo-confirm"]).to eq(I18n.t("announcements.management.confirm_withdrawal"))
            end
          else
            expect(entry.css("form")).to be_empty
          end
        end

        get detail_path
        expect(response).to have_http_status(:ok)
        page = Nokogiri::HTML(response.body)
        detail = page.at_css("article[aria-labelledby='managed-announcement-title']")
        expect(detail.at_css("#managed-announcement-title").text).to eq(announcement.title)
        expect(detail.at_css("p").text).to eq(announcement.body)
        expect(detail.at_css("header").text).to include(status)
        expect(detail.at_css("time")&.text).to eq(announcement.published_at && I18n.l(announcement.published_at, format: :short))
        expect(detail.css("form")).to be_empty
        expect(detail.css("a").map { |link| link["href"] }).to eq(announcement.withdrawn? ? [] : [ edit_path ])
        expect(page.at_css("main a[data-back-link][href='#{list_path}']")).to be_present

        if announcement.published?
          get edit_path
          expect(response).to have_http_status(:ok)
          next
        end

        if announcement.withdrawn?
          get edit_path
          expect(response).to redirect_to(root_path)
        end

        get announcement_path(announcement)
        expect(response).to have_http_status(:not_found)
        if group
          get group_announcement_path(group, announcement)
          expect(response).to have_http_status(:not_found)
        end
      end

      get(group ? group_announcements_path(group) : announcements_path)
      expect(listed_titles).to eq([ published.title ])
    end
  end

  it "separates the default club feed from announcements while preserving direct URL visibility" do
    membership = club.group_memberships.create!(user: reader, status: :active)
    system = publish("Public maintenance", author: operator)
    previous = publish("Previous meeting", author: club_admin, group: club)
    current = publish("Latest private meeting", author: club_admin, group: club)
    withdrawn = publish("Withdrawn meeting", author: club_admin, group: club)
    withdrawn.withdraw!
    draft = Announcement.create!(title: "Draft meeting", body: "Hidden", author: club_admin, group: club)
    post = club_admin.jjaeks.create!(group: club, content: "A separate club feed post")

    sign_in reader
    get announcements_path
    expect(listed_titles).to eq([ current.title, previous.title, system.title ])
    get announcements_path(filter: "system")
    expect(listed_titles).to eq([ system.title ])
    get announcements_path(filter: "group")
    expect(listed_titles).to eq([ current.title, previous.title ])
    get group_path(club)
    expect(response.body).to include(post.content)
    expect(response.body).not_to include(current.title, previous.title, withdrawn.title, draft.title)
    page = Nokogiri::HTML(response.body)
    title_card = page.at_css("h1").ancestors("section").first
    announcement_link = title_card.at_css("a[href='#{group_announcements_path(club)}']")
    expect(announcement_link.text.strip).to eq(I18n.t("announcements.title"))
    expect(announcement_link["class"]).to include("ui-button-secondary")
    expect(page.at_css("nav[aria-label='동아리 콘텐츠']")).to be_nil

    get group_announcements_path(club)
    expect(listed_titles).to eq([ current.title, previous.title ])
    expect(response.body).not_to include(post.content)
    page = Nokogiri::HTML(response.body)
    heading = page.at_css("main header h1")
    expect(heading.text.strip).to eq(I18n.t("announcements.title"))
    expect(heading.parent.text).to include(club.name, I18n.t("groups.types.private_group"), I18n.t("groups.current_statuses.active"))
    expect(heading.parent.at_css("[data-icon='users-round']")).to be_present
    expect(page.at_css("main a[data-back-link][href='#{groups_path}']")).to be_present
    expect(page.at_css("main nav[aria-label='동아리 콘텐츠']")).to be_nil
    expect(page.css("main a[href='#{group_path(club)}'], main a[href='#{group_announcements_path(club)}']")).to be_empty

    get group_announcement_path(club, current)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(current.body)
    get group_managed_announcement_path(club, current)
    expect(response).to redirect_to(root_path)
    [ withdrawn, draft ].each do |hidden|
      get announcement_path(hidden)
      expect(response).to have_http_status(:not_found)
    end

    membership.destroy!
    get announcements_path
    expect(listed_titles).to eq([ system.title ])
    get group_announcements_path(club)
    expect(response).to redirect_to(root_path)
    get announcement_path(current)
    expect(response).to have_http_status(:not_found)
    get group_announcement_path(club, current)
    expect(response).to have_http_status(:not_found)
  end

  it "uses the existing public, member and moderation boundaries for reading" do
    system = publish("System maintenance", author: operator)
    public_club = Group.create!(name: "Public club", group_admin: club_admin, lifecycle_status: :active)
    approval_club = Group.create!(name: "Approval club", group_admin: club_admin, lifecycle_status: :active, group_type: :approval_group)
    approval_club.group_memberships.create!(user: reader, status: :pending)
    public_announcement = publish("Public meeting", author: club_admin, group: public_club)
    approval_announcement = publish("Members' meeting", author: club_admin, group: approval_club)

    get announcements_path
    expect(response).to redirect_to(new_user_session_path)
    get announcement_path(system)
    expect(response).to redirect_to(new_user_session_path)

    sign_in reader
    get announcements_path
    expect(listed_titles).to eq([ public_announcement.title, system.title ])
    get group_path(approval_club)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{group_announcements_path(approval_club)}']")).to be_nil
    get announcement_path(approval_announcement)
    expect(response).to have_http_status(:not_found)

    public_club.update!(operation_suspended_at: Time.current)
    get announcement_path(public_announcement)
    expect(response).to have_http_status(:ok)
  end

  it "keeps the active filter on subsequent pages" do
    older = publish("First system notice", author: operator)
    20.times { |index| publish("System notice #{index}", author: operator) }
    publish("Private club notice", author: club_admin, group: club)
    sign_in reader

    get announcements_path(filter: "system")
    expect(listed_titles.size).to eq(20)
    expect(listed_titles).not_to include(older.title)
    next_page = Nokogiri::HTML(response.body).css("a").find { |link| link.text.strip == I18n.t("pagination.next") }
    expect(Rack::Utils.parse_query(URI.parse(next_page["href"]).query)).to include("filter" => "system", "page" => "2")
    get next_page["href"]
    expect(listed_titles).to eq([ older.title ])
  end

  it "opens announcements from the inbox and uses the existing read state" do
    membership = club.group_memberships.create!(user: reader, status: :active)
    announcement = publish("Member-only notice", author: club_admin, group: club)
    AnnouncementNotificationJob.perform_now(announcement.id)
    notification = reader.received_notifications.find_by!(notifiable: announcement)
    expect(notification).to be_unread

    sign_in reader
    get notifications_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("a[href='#{announcements_path}']")).to be_present
    item = page.at_css("article a[href='#{announcement_path(announcement)}']")
    expect(notification_text(item)).to include(
      I18n.t("announcements.notification.published_html", sender: club.name, title: announcement.title)
    )
    identity = item.at_css("[data-notification-identity]")
    expect(notification_text(identity)).to eq(club.name)
    expect(identity.at_css("[data-icon='users-round']")).to be_present
    expect(item.text).not_to include(club_admin.name)
    expect(notification.reload).not_to be_unread
    get announcement_path(announcement)
    expect(response.body).to include(announcement.body)

    membership.destroy!
    get notifications_path
    expect(response.body).not_to include(announcement.title, club.name)
    item = Nokogiri::HTML(response.body).at_css("article a[href='#{announcements_path}']")
    expect(item).to be_present
    expect(item.at_css("[data-notification-identity]")).to be_nil
  end

  it "shows the same system sender and logo in the list, detail and inbox" do
    sign_in reader
    announcement = publish("System branding notice <i data-injected='title'>", author: operator)
    AnnouncementNotificationJob.perform_now(announcement.id)

    detail_path = announcement_path(announcement)
    {
      announcements_path => "article a[href='#{detail_path}']",
      detail_path => "article header",
      notifications_path => "article a[href='#{detail_path}']"
    }.each do |path, selector|
      get path
      display = Nokogiri::HTML(response.body).at_css(selector)
      expect(display.text).to include("책짹 운영자")
      expect(display.text).not_to include(operator.name, "시스템 관리자")
      expect(display.css("img").map { |image| image["src"] }).to contain_exactly(a_string_including("system_admin_128"))
    end
    item = Nokogiri::HTML(response.body).at_css("article a[href='#{detail_path}']")
    expect(item.text).to include("책짹 운영자 공지 · #{announcement.title}")
    expect(item.at_css("[data-notification-identity] .inline-block.align-middle > img.size-6")).to be_present
    expect(item.at_css("[data-injected]")).to be_nil

    announcement.withdraw!
    get notifications_path
    inbox_item = Nokogiri::HTML(response.body).at_css("article a[href='#{announcements_path}']")
    expect(inbox_item.text).to include(I18n.t("announcements.notification.unavailable"))
    expect(inbox_item.at_css("img")).to be_nil
  end

  it "shows the current club branding and the system sender in the same list" do
    club.group_memberships.create!(user: reader, status: :active)
    club.update!(brand_color: "blue")
    announcement = publish("Club notice", author: club_admin, group: club)
    system = publish("System notice", author: operator)
    sign_in reader
    get announcements_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("article a[href='#{announcement_path(system)}'] img")["src"]).to include("system_admin_128")
    card = page.at_css("article a[href='#{announcement_path(announcement)}']").parent
    expect(card.at_css("[data-group-color='blue']")["style"]).to include(club.brand_color_hex)
    expect(card.at_css("[data-icon='users-round']")).to be_present

    sign_in club_admin
    file = Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")
    patch group_path(club), params: { group: {
      brand_color: "red", profile_image_file: Rack::Test::UploadedFile.new(file, "image/png"), profile_image_attachment_id: ""
    } }
    expect(response).to redirect_to(group_path(club))
    club.reload
    image_path = group_image_path(club, club.profile_image_attachment, size: :card)

    [ group_members_path(club), group_managed_announcements_path(club), group_managed_announcement_path(club, announcement) ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      header = Nokogiri::HTML(response.body).at_css("main > section > header")
      expect(header.css("img").map { |image| image["src"] }).to eq([ image_path ])
    end

    sign_in reader
    get announcements_path
    card = Nokogiri::HTML(response.body).at_css("article a[href='#{announcement_path(announcement)}']").parent
    expect(card.at_css("img")["src"]).to eq(image_path)
    expect(card.at_css("[data-group-color='red']")["style"]).to include(club.brand_color_hex)

    {
      group_announcements_path(club) => "main > section > header",
      group_announcement_path(club, announcement) => "article header",
      announcement_path(announcement) => "article header"
    }.each do |path, selector|
      get path
      expect(response).to have_http_status(:ok)
      header = Nokogiri::HTML(response.body).at_css(selector)
      expect(header.css("img").map { |image| image["src"] }).to eq([ image_path ])
      expect(header.css("h1").size).to eq(1)
    end
  ensure
    club.profile_image.blob.delete if club.profile_image.attached?
  end
end
