require "rails_helper"

RSpec.describe "Group branding", type: :request do
  let(:admin) { User.create!(name: "Branding admin", email: "branding-admin@example.com", password: "password123!") }
  let(:reader) { User.create!(name: "Branding reader", email: "branding-reader@example.com", password: "password123!") }
  let(:group) { Group.create!(group_admin: admin, name: "Branded readers", lifecycle_status: :active, group_type: :private_group) }

  def image_upload(format = "png")
    source = Rails.root.join("app/assets/images/avatars/user_profile_01_128.png")
    return Rack::Test::UploadedFile.new(source, "image/png") if format == "png"

    file = Tempfile.new([ "group-branding", ".#{format}" ])
    Vips::Image.new_from_file(source.to_s).write_to_file(file.path)
    Rack::Test::UploadedFile.new(file.path, format == "jpg" ? "image/jpeg" : "image/webp")
  ensure
    file&.close!
  end

  def upload_branding(target = group)
    sign_in admin
    patch group_path(target), params: { group: {
      profile_image_file: image_upload, profile_image_attachment_id: "",
      cover_image_file: image_upload, cover_image_attachment_id: ""
    } }
    expect(response).to have_http_status(:found)
    target.reload
  end

  after do
    ActiveStorage::Blob.where("metadata::jsonb @> ?", { group_image: true }.to_json).find_each do |blob|
      blob.variant_records.each { |variant| variant.image.blob.delete if variant.image.attached? }
      blob.delete
    end
  end

  it "serves and purges both production images and their variants from the group image service" do
    Dir.mktmpdir("group-images") do |root|
      services = ActiveStorage::Service::Registry.new(oci_group_images: { service: "Disk", root: root })
      allow(ActiveStorage::Blob).to receive(:services).and_return(services)
      allow(Rails.env).to receive(:production?).and_return(true)

      upload_branding
      storage = services.fetch(:oci_group_images)
      profile = group.profile_image_attachment
      cover = group.cover_image_attachment
      originals = [ profile.blob, cover.blob ]

      [ [ profile, :card ], [ cover, :cover ] ].each do |attachment, size|
        get group_image_path(group, attachment, size: size)
        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq("image/webp")
      end

      variants = originals.map { |blob| blob.variant_records.sole.image.blob }
      (originals + variants).each do |blob|
        expect(blob.service_name).to eq("oci_group_images")
        expect(storage.exist?(blob.key)).to be(true)
      end

      patch group_path(group), params: { group: {
        remove_profile_image: "1", profile_image_attachment_id: profile.id,
        remove_cover_image: "1", cover_image_attachment_id: cover.id
      } }
      expect(response).to redirect_to(group_path(group))

      originals.each { |blob| PurgeGroupImageJob.perform_now(blob.id) }
      (originals + variants).each { |blob| expect(storage.exist?(blob.key)).to be(false) }
    end
  end

  it "keeps the branding update when Active Job returns false for a purge enqueue" do
    upload_branding
    profile = group.profile_image_attachment
    cover = group.cover_image_attachment
    old_blobs = [ profile.blob, cover.blob ]
    old_blobs.each { |blob| blob.update!(created_at: 25.hours.ago) }
    adapter = ActiveJob::QueueAdapters::TestAdapter.new
    allow(PurgeGroupImageJob).to receive(:queue_adapter).and_return(adapter)
    allow(adapter).to receive(:enqueue).and_wrap_original do |enqueue, job|
      raise ActiveJob::EnqueueError, "Queue unavailable" if job.arguments == [ profile.blob_id ]

      enqueue.call(job)
    end
    allow(Rails.logger).to receive(:error).and_call_original

    patch group_path(group), params: { group: {
      profile_image_attachment_id: profile.id, profile_image_file: image_upload,
      cover_image_attachment_id: cover.id, remove_cover_image: "1", brand_color: "teal"
    } }

    expect(response).to redirect_to(group_path(group))
    expect(group.reload.brand_color).to eq("teal")
    replacement = group.profile_image_attachment
    expect(replacement.blob_id).not_to eq(profile.blob_id)
    expect(group.cover_image).not_to be_attached
    expect(adapter.enqueued_jobs.map { |job| job.fetch(:args) }).to eq([ [ cover.blob_id ] ])
    old_blobs.each do |blob|
      expect(blob.reload.attachments).to be_empty
      expect(blob.service.exist?(blob.key)).to be(true)
    end
    expect(Rails.logger).to have_received(:error).with(
      "Image purge enqueue failed job=PurgeGroupImageJob blob_id=#{profile.blob_id} error=ActiveJob::EnqueueError"
    )

    allow(adapter).to receive(:enqueue).and_call_original
    adapter.perform_enqueued_jobs = true
    CleanupGroupImagesJob.perform_now
    old_blobs.each do |blob|
      expect(ActiveStorage::Blob.exists?(blob.id)).to be(false)
      expect(blob.service.exist?(blob.key)).to be(false)
    end
    expect(group.reload.profile_image_attachment).to eq(replacement)
  end

  it "gives information and branding separate PATCH forms while preserving the single application form" do
    sign_in admin
    get edit_group_path(group)
    page = Nokogiri::HTML(response.body)
    forms = page.css("form[action='#{group_path(group)}']")
    expect(forms.size).to eq(2)
    information = page.at_css("#group-information-form")
    fields = information.css("input[name^='group['], textarea, select").map { |field| field["name"] }
    expect(fields).to contain_exactly("group[name]", "group[description]")
    branding = page.at_css("#group-branding-form")
    expect(branding.css("input[type='file']").size).to eq(2)
    expect(branding.at_css("input[name='group[name]'], textarea, select")).to be_nil
    forms.each do |form|
      expect(form.at_css("input[name='_method']")["value"]).to eq("patch")
      expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("groups.actions.update"))
      expect(form.css("form")).to be_empty
    end

    get new_group_path
    page = Nokogiri::HTML(response.body)
    form = page.at_css("form[action='#{groups_path}']")
    expect(page.css("form[action='#{groups_path}']").size).to eq(1)
    expect(form.at_css("input[name='group[name]']")).to be_present
    expect(form.at_css("select[name='group[group_type]']")).to be_present
    expect(form.at_css("textarea[name='group[application_purpose]']")).to be_present
    expect(page.at_css("#group-branding-settings")).to be_nil
    expect(form.at_css("input[type='submit']")["value"]).to eq(I18n.t("groups.actions.create"))
  end

  it "saves information and branding independently and keeps failed inputs and existing images" do
    upload_branding
    group.update!(description: "Before", brand_color: "blue")
    original_ids = [ group.profile_image_attachment.id, group.cover_image_attachment.id ]

    patch group_path(group), params: { group: { name: "Updated readers", description: "After" } }
    expect(response).to redirect_to(group_path(group.reload))
    expect(group).to have_attributes(name: "Updated readers", description: "After", brand_color: "blue")
    expect([ group.profile_image_attachment.id, group.cover_image_attachment.id ]).to eq(original_ids)

    patch group_path(group), params: { group: { name: "", description: "Unsaved description" } }
    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#group-information-form [role='alert']:not([hidden])")).to be_present
    expect(page.at_css("#group-branding-form [role='alert']:not([hidden])")).to be_nil
    expect(page.at_css("#group-information-form textarea").text.strip).to eq("Unsaved description")
    expect(group.reload).to have_attributes(name: "Updated readers", description: "After", brand_color: "blue")
    expect([ group.profile_image_attachment.id, group.cover_image_attachment.id ]).to eq(original_ids)

    patch group_path(group), params: { group: {
      brand_color: "invalid", profile_image_file: image_upload, profile_image_attachment_id: original_ids.first,
      remove_cover_image: "1", cover_image_attachment_id: original_ids.last
    } }
    expect(response).to have_http_status(:unprocessable_content)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#group-branding-form [role='alert']:not([hidden])")).to be_present
    expect(page.at_css("#group-information-form [role='alert']:not([hidden])")).to be_nil
    expect(group.reload).to have_attributes(name: "Updated readers", description: "After", brand_color: "blue")
    expect([ group.profile_image_attachment.id, group.cover_image_attachment.id ]).to eq(original_ids)

    patch group_path(group), params: { group: {
      brand_color: "teal", profile_image_file: image_upload, profile_image_attachment_id: original_ids.first,
      remove_cover_image: "1", cover_image_attachment_id: original_ids.last
    } }
    expect(response).to redirect_to(group_path(group.reload))
    expect(group).to have_attributes(name: "Updated readers", description: "After", brand_color: "teal")
    expect(group.profile_image_attachment.id).not_to eq(original_ids.first)
    expect(group.cover_image).not_to be_attached
  end

  it "uploads, independently replaces, and removes both images while saving an allowed color" do
    upload_branding
    profile_id = group.profile_image_attachment.id
    cover_id = group.cover_image_attachment.id

    patch group_path(group), params: { group: {
      profile_image_file: image_upload("jpg"), profile_image_attachment_id: profile_id, brand_color: "blue"
    } }
    expect(response).to redirect_to(group_path(group))
    expect(group.reload.profile_image_attachment.id).not_to eq(profile_id)
    expect(group.cover_image_attachment.id).to eq(cover_id)
    expect(group.brand_color).to eq("blue")
    get group_image_path(group, profile_id, size: :card)
    expect(response).to have_http_status(:not_found)

    profile_id = group.profile_image_attachment.id
    patch group_path(group), params: { group: { cover_image_file: image_upload("webp"), cover_image_attachment_id: cover_id } }
    expect(response).to redirect_to(group_path(group))
    expect(group.reload.cover_image_attachment.id).not_to eq(cover_id)
    expect(group.profile_image_attachment.id).to eq(profile_id)

    patch group_path(group), params: { group: { remove_profile_image: "1", profile_image_attachment_id: profile_id } }
    expect(response).to redirect_to(group_path(group))
    expect(group.reload.profile_image).not_to be_attached
    expect(group.cover_image).to be_attached
    patch group_path(group), params: { group: { remove_cover_image: "1", cover_image_attachment_id: group.cover_image_attachment.id } }
    expect(response).to redirect_to(group_path(group))
    expect(group.reload.cover_image).not_to be_attached
  end

  it "rejects the entire branding update when an older tab removes or replaces an image" do
    upload_branding
    get edit_group_path(group)
    form = Nokogiri::HTML(response.body).at_css("#group-branding-form")
    profile_id = form.at_css("input[name='group[profile_image_attachment_id]']")["value"]
    cover_id = form.at_css("input[name='group[cover_image_attachment_id]']")["value"]

    patch group_path(group), params: { group: {
      profile_image_file: image_upload, profile_image_attachment_id: profile_id,
      cover_image_file: image_upload, cover_image_attachment_id: cover_id, brand_color: "blue"
    } }
    expect(response).to redirect_to(group_path(group))
    group.reload
    latest_profile_id = group.profile_image_attachment.id
    latest_cover_id = group.cover_image_attachment.id

    [
      { remove_profile_image: "1", profile_image_attachment_id: profile_id,
        cover_image_file: image_upload, cover_image_attachment_id: latest_cover_id },
      { cover_image_file: image_upload, cover_image_attachment_id: cover_id }
    ].each do |changes|
      patch group_path(group), params: { group: changes.merge(brand_color: "red") }

      expect(response).to have_http_status(:unprocessable_content)
      form = Nokogiri::HTML(response.body).at_css("#group-branding-form")
      expect(form.at_css("[role='alert']:not([hidden])").text).to include(I18n.t("groups.branding.image_conflict"))
      expect(form.at_css("input[name='group[profile_image_attachment_id]']")["value"]).to eq(latest_profile_id.to_s)
      expect(group.reload.brand_color).to eq("blue")
      expect(group.profile_image_attachment.id).to eq(latest_profile_id)
      expect(group.cover_image_attachment.id).to eq(latest_cover_id)
    end
  end

  it "preserves both attachments and settings if a replacement fails validation" do
    upload_branding
    ids = [ group.profile_image_attachment.id, group.cover_image_attachment.id ]

    patch group_path(group), params: { group: {
      name: "Do not save", brand_color: "#123456", profile_image_file: image_upload,
      profile_image_attachment_id: ids.first, remove_cover_image: "1", cover_image_attachment_id: ids.last
    } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(group.reload.name).to eq("Branded readers")
    expect(group.brand_color).to be_nil
    expect([ group.profile_image_attachment.id, group.cover_image_attachment.id ]).to eq(ids)
    expect(response.body).to include("/images/#{ids.first}?size=card")
  end

  it "rejects damaged, unsupported, oversized, and signed-blob uploads without changing existing images" do
    upload_branding
    ids = [ group.profile_image_attachment.id, group.cover_image_attachment.id ]
    invalid_files = [ [ "broken.png", "image/png", "not an image" ],
      [ "vector.svg", "image/svg+xml", '<svg xmlns="http://www.w3.org/2000/svg"></svg>' ],
      [ "large.png", "image/png", "x" * (5.megabytes + 1) ] ]

    invalid_files.each do |filename, content_type, contents|
      Tempfile.create([ "invalid-group-image", File.extname(filename) ]) do |file|
        file.binmode
        file.write(contents)
        file.flush
        %w[profile_image_file cover_image_file].each do |field|
          patch group_path(group), params: { group: { name: "Do not save", field => Rack::Test::UploadedFile.new(file.path, content_type) } }
          expect(response).to have_http_status(:unprocessable_content)
          expect(group.reload.name).to eq("Branded readers")
          expect([ group.profile_image_attachment.id, group.cover_image_attachment.id ]).to eq(ids)
        end
      end
    end
    patch group_path(group), params: { group: { profile_image_file: group.profile_image.blob.signed_id } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(group.reload.profile_image_attachment.id).to eq(ids.first)
  end

  it "allows only the current group administrator to change branding" do
    upload_branding
    group.group_memberships.create!(user: reader, status: :active)
    sign_in reader
    profile_id = group.profile_image_attachment.id
    patch group_path(group), params: { group: { brand_color: "red", remove_profile_image: "1", cover_image_file: image_upload } }
    expect(response).to redirect_to(root_path)
    expect(group.reload.brand_color).to be_nil
    expect(group.profile_image_attachment.id).to eq(profile_id)

    sign_in admin
    group.update!(operation_suspended_at: Time.current)
    patch group_path(group), params: { group: { remove_profile_image: "1" } }
    expect(response).to redirect_to(root_path)
    expect(group.reload.profile_image_attachment.id).to eq(profile_id)
  end

  it "checks current group access for each variant and prevents other-parent and public URL bypasses" do
    upload_branding
    profile = group.profile_image_attachment
    cover = group.cover_image_attachment
    paths = [ group_image_path(group, profile, size: :card), group_image_path(group, profile, size: :detail),
      group_image_path(group, cover, size: :cover) ]
    paths.each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("image/webp")
      expect(response.headers["Cache-Control"]).to include("private", "no-store")
      expect(response.headers["Location"]).to be_nil
    end
    get group_image_path(group, profile, size: :original)
    expect(response).to have_http_status(:not_found)
    other = Group.create!(group_admin: admin, name: "Other group", lifecycle_status: :active)
    get group_image_path(other, profile, size: :card)
    expect(response).to have_http_status(:not_found)

    # 실제 세션을 전환해 관리자 권한이 남아 있지 않은지 확인한다.
    delete destroy_user_session_path
    expect(response).to redirect_to(new_user_session_path)

    post user_session_path, params: {
      user: { email: reader.email, password: "password123!" }
    }
    expect(response).to redirect_to(root_path)

    get account_settings_path
    expect(response.body).to include(%(value="#{reader.name}"))

    paths.each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
    membership = group.group_memberships.create!(user: reader, status: :active)
    get paths.first
    expect(response).to have_http_status(:ok)
    membership.destroy!
    get paths.first
    expect(response).to have_http_status(:not_found)

    ActiveStorage::Attachment.create!(record: reader, name: "avatar", blob: profile.blob)
    get user_avatar_image_path(reader, size: 128)
    expect(response).to have_http_status(:not_found)
    get "/rails/active_storage/blobs/redirect/#{profile.blob.signed_id}/image.webp"
    expect(response).to have_http_status(:not_found)

    sign_out reader
    get paths.first
    expect(response).to redirect_to(new_user_session_path)
  end

  it "does not deliver a variant if the viewer is suspended during image processing" do
    upload_branding
    allow(ImageProcessingLock).to receive(:synchronize).and_wrap_original do |original, &process|
      original.call(&process).tap { User.where(id: admin.id).update_all(suspended_at: Time.current) }
    end

    get group_image_path(group, group.profile_image_attachment, size: :card)

    expect(response).to have_http_status(:not_found)
  end

  it "serves branding on the past card and restricted detail only to an eligible reader" do
    upload_branding
    membership = group.group_memberships.create!(user: reader, status: :active)
    post_record = admin.jjaeks.create!(group:, content: "PRIVATE GROUP POST")
    card_path = group_image_path(group, group.profile_image_attachment, size: :card)
    detail_path = group_image_path(group, group.profile_image_attachment, size: :detail)
    cover_path = group_image_path(group, group.cover_image_attachment, size: :cover)
    sign_in reader
    delete group_group_membership_path(group, membership)
    expect(response).to redirect_to(groups_path)

    get groups_path
    card = Nokogiri::HTML(response.body).at_css("[data-past-group-id='#{group.id}']")
    expect(card.at_css("img[src='#{card_path}']")["class"].split).to include("h-12", "w-12")
    expect(card.at_css("[data-group-members], [data-field='active-member-count']")).to be_nil
    expect(card.at_css("img[src='#{cover_path}']")).to be_nil

    get group_path(group.id)
    heading = Nokogiri::HTML(response.body).at_css("#group-cleanup-heading")
    expect(heading.css("img").map { |image| image["src"] }).to eq([ cover_path, detail_path ])
    [ card_path, detail_path, cover_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("image/webp")
      expect(response.headers["Cache-Control"]).to include("private", "no-store")
    end
    get jjaek_path(post_record)
    expect(response).to have_http_status(:not_found)

    stranger = User.create!(name: "Unrelated reader", email: "branding-unrelated-reader@example.com", password: "password123!")
    sign_in stranger
    get group_path(group.id)
    expect(response).to redirect_to(groups_path)
    [ card_path, detail_path, cover_path ].each do |path|
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it "does not save an image replacement or removal if the administrator is suspended during preparation" do
    upload_branding
    profile_id = group.profile_image_attachment.id
    cover_id = group.cover_image_attachment.id
    allow(ImageProcessingLock).to receive(:synchronize).and_wrap_original do |original, &process|
      original.call(&process).tap { User.where(id: admin.id).update_all(suspended_at: Time.current) }
    end

    patch group_path(group), params: { group: {
      profile_image_file: image_upload, profile_image_attachment_id: profile_id,
      remove_cover_image: "1", cover_image_attachment_id: cover_id, brand_color: "red"
    } }

    expect(response).to redirect_to(root_path)
    expect(group.reload.brand_color).to be_nil
    expect(group.profile_image_attachment.id).to eq(profile_id)
    expect(group.cover_image_attachment.id).to eq(cover_id)
  end

  it "shows the group color stripe both with and without the cover image" do
    group.update!(brand_color: "red")
    sign_in admin
    get group_path(group)

    header = Nokogiri::HTML(response.body).at_css("main > section > section")
    expect(header.element_children.first.at_css("h1").text).to include(group.name)
    expect(header.at_css("[data-group-color='red']")["style"]).to include(group.brand_color_hex)

    upload_branding
    get group_path(group)

    header = Nokogiri::HTML(response.body).at_css("main > section > section")
    cover_path = group_image_path(group, group.cover_image_attachment, size: :cover)
    expect(header.element_children.first.at_css("img")["src"]).to eq(cover_path)
    expect(header.at_css("h1").text).to include(group.name)
    expect(header.at_css("[data-group-color='red']")["style"]).to include(group.brand_color_hex)
  end

  it "shows profile thumbnails on accessible cards and uses an icon for private name-only search results" do
    upload_branding
    profile_path = group_image_path(group, group.profile_image_attachment, size: :card)
    get groups_path
    expect(Nokogiri::HTML(response.body).at_css("img[src='#{profile_path}']")).to be_present
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    order_image = Nokogiri::HTML(response.body).at_css("img[src='#{profile_path}']")
    expect(order_image["class"].split).to include("h-12", "w-12")
    source = admin.jjaeks.create!(content: "Branded share source")
    get new_jjaek_path(quoted_jjaek_id: source.id, share_to_group: 1)
    choice = Nokogiri::HTML(response.body).at_css("input[name='jjaek[group_id]'][value='#{group.id}']").ancestors("label").first
    expect(choice.at_css("img[src='#{profile_path}']")["class"].split).to include("h-12", "w-12")
    get group_path(group)
    expect(response.body).to include(group_image_path(group, group.profile_image_attachment, size: :detail),
      group_image_path(group, group.cover_image_attachment, size: :cover))
    cover = Nokogiri::HTML(response.body).at_css(%(img[src="#{group_image_path(group, group.cover_image_attachment, size: :cover)}"]))
    expect(cover.parent["class"].split).to include("h-32", "sm:h-48")
    get search_path(q: group.name, type: "groups")
    expect(response.body).to include(profile_path)
    expect(response.body).not_to include(group_image_path(group, group.cover_image_attachment, size: :cover))

    sign_in reader
    get search_path(q: group.name, type: "groups")
    expect(response.body).not_to include(profile_path)
    expect(Nokogiri::HTML(response.body).at_css("[data-icon='users-round']")).to be_present

    discoverable = Group.create!(group_admin: admin, name: "Discovered branding", lifecycle_status: :active)
    get discovery_path
    icon = Nokogiri::HTML(response.body).at_css("#discovery_group [data-icon='users-round']")
    expect(icon.parent["class"].split).to include("h-14", "w-14")
    upload_branding(discoverable)
    sign_in reader
    get discovery_path
    expect(response.body).to include(group_image_path(discoverable, discoverable.profile_image_attachment, size: :card))
    image = Nokogiri::HTML(response.body).at_css("#discovery_group img[src='#{group_image_path(discoverable, discoverable.profile_image_attachment, size: :card)}']")
    expect(image["class"].split).to include("h-14", "w-14")
    expect(response.body).not_to include(group_image_path(discoverable, discoverable.cover_image_attachment, size: :cover))
  end

  it "uses the same group thumbnail and truncated name in the admin table and mobile card" do
    group.update!(name: "A reading group with a deliberately long name")
    upload_branding
    profile_path = group_image_path(group, group.profile_image_attachment, size: :card)
    investigator = User.create!(name: "Branding investigator", email: "branding-investigator@example.com",
                                password: "password123!", global_admin: true)
    sign_in investigator
    get admin_groups_path

    page = Nokogiri::HTML(response.body)
    identities = page.css("#group_#{group.id} [data-field='group-name'], #admin_inventory_card_group_#{group.id} [data-field='group-name']")
    expect(identities.size).to eq(2)
    identities.each do |identity|
      expect(identity.at_css("img[src='#{profile_path}']")).to be_present
      name = identity.at_css("a[href='#{group_path(group)}']")
      expect(name.text.strip).to eq(group.name.truncate(15))
      expect(name["title"]).to eq(group.name)
      expect(identity.at_css("[data-field='current-status']").text.strip).to eq("운영 중")
    end
  end

  it "uses icons for inaccessible past groups and images for accessible past groups in the dialog" do
    upload_branding
    group.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    public_past = Group.create!(group_admin: admin, name: "Public past readers", lifecycle_status: :active)
    public_past.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    upload_branding(public_past)
    reader.group_list_hidings.create!(group: public_past)
    current = Group.create!(group_admin: admin, name: "Current icon readers", lifecycle_status: :active)
    current.group_memberships.create!(user: reader, status: :active)
    sign_in reader

    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    private_card = page.at_css("[data-past-group-id='#{group.id}']")
    expect(private_card.at_css("[data-icon='users-round']")).to be_present
    expect(private_card.css("img")).to be_empty
    expect(response.body).not_to include(group_image_path(group, group.profile_image_attachment, size: :card))
    public_card = page.at_css("[data-hidden-groups] [data-past-group-id='#{public_past.id}']")
    public_image = public_card.at_css("img[src='#{group_image_path(public_past, public_past.profile_image_attachment, size: :card)}']")
    expect(public_image["class"].split).to include("h-12", "w-12")
    expect(page.at_css("[data-membership-id] [data-icon='users-round']")).to be_present
  end

  it "shows branding in current and excluded cards for a retained member during reactivation review" do
    upload_branding
    group.group_memberships.create!(user: reader, status: :active)
    group.update!(lifecycle_status: :inactive, closure_reason: "Closed", closed_at: Time.current)
    group.pending_approval!
    path = group_image_path(group, group.profile_image_attachment, size: :card)
    sign_in reader

    get groups_path
    page = Nokogiri::HTML(response.body)
    card = page.at_css("[data-group-grid] a[href='#{group_path(group)}']").ancestors("article").first
    expect(card.at_css("img[src='#{path}']")).to be_present

    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-membership-id] img[src='#{path}']")).to be_present

    reader.group_list_hidings.create!(group:)
    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-hidden-groups] img[src='#{path}']")).to be_present
  end

  it "colors group activity and detail feeds using each post's destination, including book posts and requotes" do
    group.update!(brand_color: "red")
    other = Group.create!(group_admin: admin, name: "Blue readers", lifecycle_status: :active, brand_color: "blue")
    post = admin.jjaeks.create!(group:, content: "Red group post")
    source = admin.jjaeks.create!(content: "Personal public source")
    requote = admin.jjaeks.create!(group: other, quoted_jjaek: source, content: "Blue group requote")
    book_post = create_jjaek_with_books(user: admin, group: other, content: "Blue book post",
      books: [ Book.create!(title: "Group branding book") ])
    sign_in admin

    get groups_path
    page = Nokogiri::HTML(response.body)
    [ [ post, group ], [ requote, other ], [ book_post, other ] ].each do |jjaek, destination|
      card = page.at_css("article#jjaek_#{jjaek.id}")
      stripe = card.at_css("[data-group-color]")
      expect(stripe["data-group-color"]).to eq(destination.brand_color)
      expect(stripe["style"]).to include(destination.brand_color_hex)
      expect(card.at_css("a[href='#{group_path(destination)}']")).to be_present
    end

    get group_path(other)
    page = Nokogiri::HTML(response.body)
    [ requote, book_post ].each do |jjaek|
      stripes = page.css("article#jjaek_#{jjaek.id} [data-group-color]")
      expect(stripes.size).to eq(1)
      expect(stripes.first["data-group-color"]).to eq("blue")
    end
    get group_path(group)
    expect(Nokogiri::HTML(response.body).at_css("article#jjaek_#{post.id} [data-group-color]")["data-group-color"]).to eq("red")

    [ root_path, user_path(admin), search_path(q: "Blue", type: "jjaeks"),
      search_path(q: other.name, type: "groups"), jjaek_path(requote) ].each do |path|
      get path
      expect(Nokogiri::HTML(response.body).css("[data-group-color]")).to be_empty
    end
  end

  it "colors group cards in the carousel and all three management sections" do
    group.update!(brand_color: "teal")
    group.group_memberships.create!(user: reader, status: :active)
    past = Group.create!(group_admin: admin, name: "Past violet readers", lifecycle_status: :active,
      group_type: :private_group, brand_color: "violet")
    past.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    excluded = Group.create!(group_admin: admin, name: "Excluded readers", lifecycle_status: :active)
    excluded.group_membership_events.create!(user: reader, actor: reader, event_type: :left)
    reader.group_list_hidings.create!(group: excluded)
    sign_in reader

    get groups_path
    page = Nokogiri::HTML(response.body)
    current_card = page.at_css("[data-group-grid] a[href='#{group_path(group)}']").ancestors("article").first
    expect(current_card.at_css("[data-group-color]")["data-group-color"]).to eq("teal")
    past_card = page.at_css("[data-past-group-id='#{past.id}']")
    expect(past_card.at_css("[data-group-color]")["data-group-color"]).to eq("violet")
    expect(past_card.text).to include(I18n.t("groups.past_membership.statuses.left"))
    expect(past_card.at_css("a[href='#{group_path(past.id)}']")).to be_present
    expect(past_card.css("img, [data-group-members]")).to be_empty

    get groups_membership_order_path, headers: { "Turbo-Frame" => "group-membership-order-frame" }
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    {
      "[data-group-membership-sort-target='list']" => group,
      "[data-past-groups]" => past,
      "[data-hidden-groups]" => excluded
    }.each do |section, club|
      stripe = page.at_css("#{section} [data-managed-group-id='#{club.id}'] [data-group-color]")
      expect(stripe["data-group-color"]).to eq(club.effective_brand_color)
      expect(stripe["style"]).to include(club.brand_color_hex)
    end
  end
end
