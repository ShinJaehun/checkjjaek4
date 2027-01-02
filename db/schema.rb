# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "action_text_rich_texts", force: :cascade do |t|
    t.string "name", null: false
    t.text "body"
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["record_type", "record_id", "name"], name: "index_action_text_rich_texts_uniqueness", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "announcement_deliveries", force: :cascade do |t|
    t.bigint "announcement_id", null: false
    t.bigint "recipient_id", null: false
    t.index ["announcement_id", "recipient_id"], name: "idx_on_announcement_id_recipient_id_98ded64939", unique: true
    t.index ["recipient_id"], name: "index_announcement_deliveries_on_recipient_id"
  end

  create_table "announcements", force: :cascade do |t|
    t.bigint "author_id", null: false
    t.bigint "group_id"
    t.string "title", limit: 200, null: false
    t.text "body", null: false
    t.datetime "published_at"
    t.datetime "withdrawn_at"
    t.integer "lock_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "edit_version", default: 0, null: false
    t.index ["author_id"], name: "index_announcements_on_author_id"
    t.index ["group_id"], name: "index_announcements_on_group_id"
    t.index ["published_at", "id"], name: "index_announcements_on_publication_order", order: :desc, where: "((published_at IS NOT NULL) AND (withdrawn_at IS NULL))"
    t.check_constraint "withdrawn_at IS NULL OR published_at IS NOT NULL AND withdrawn_at >= published_at", name: "announcements_withdrawal_after_publication"
  end

  create_table "book_activities", force: :cascade do |t|
    t.string "action", null: false
    t.bigint "book_id", null: false
    t.bigint "bookshelf_entry_id"
    t.datetime "created_at", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["action"], name: "index_book_activities_on_action"
    t.index ["book_id"], name: "index_book_activities_on_book_id"
    t.index ["bookshelf_entry_id"], name: "index_book_activities_on_bookshelf_entry_id"
    t.index ["created_at"], name: "index_book_activities_on_created_at"
    t.index ["user_id"], name: "index_book_activities_on_user_id"
  end

  create_table "book_friendships", force: :cascade do |t|
    t.bigint "addressee_id", null: false
    t.datetime "created_at", null: false
    t.bigint "requester_id", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index "LEAST(requester_id, addressee_id), GREATEST(requester_id, addressee_id)", name: "index_book_friendships_on_unordered_pair", unique: true
    t.index ["addressee_id"], name: "index_book_friendships_on_addressee_id"
    t.index ["requester_id"], name: "index_book_friendships_on_requester_id"
  end

  create_table "book_note_images", force: :cascade do |t|
    t.bigint "user_id"
    t.bigint "user_book_id"
    t.bigint "book_note_id"
    t.bigint "blob_id", null: false
    t.string "state", default: "uploading", null: false
    t.datetime "expires_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["blob_id"], name: "index_book_note_images_on_blob_id", unique: true
    t.index ["book_note_id"], name: "index_book_note_images_on_book_note_id"
    t.index ["user_book_id"], name: "index_book_note_images_on_user_book_id"
    t.index ["user_id"], name: "index_book_note_images_on_user_id"
    t.check_constraint "(state::text = 'temporary'::text) = (expires_at IS NOT NULL)", name: "book_note_images_valid_expiry"
    t.check_constraint "book_note_id IS NULL OR state::text = 'attached'::text", name: "book_note_images_valid_note_link"
    t.check_constraint "state::text = ANY (ARRAY['uploading'::character varying, 'temporary'::character varying, 'attached'::character varying, 'purging'::character varying]::text[])", name: "book_note_images_valid_state"
  end

  create_table "book_notes", force: :cascade do |t|
    t.bigint "user_book_id", null: false
    t.text "title"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "edit_version", default: 0, null: false
    t.index ["user_book_id", "created_at", "id"], name: "index_book_notes_on_user_book_id_and_created_at_and_id"
  end

  create_table "books", force: :cascade do |t|
    t.string "authors_text"
    t.datetime "created_at", null: false
    t.text "description"
    t.string "external_url"
    t.string "isbn"
    t.string "publisher"
    t.string "thumbnail"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.string "canonical_isbn"
    t.date "published_on"
    t.string "translators_text"
    t.index ["canonical_isbn"], name: "index_books_on_canonical_isbn_unique", unique: true, where: "(canonical_isbn IS NOT NULL)"
    t.index ["external_url"], name: "index_books_on_external_url_unique", unique: true, where: "(external_url IS NOT NULL)"
    t.index ["isbn"], name: "index_books_on_isbn"
  end

  create_table "bookshelf_entries", force: :cascade do |t|
    t.bigint "book_id", null: false
    t.bigint "bookshelf_id", null: false
    t.datetime "created_at", null: false
    t.integer "position", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.bigint "user_book_id", null: false
    t.index ["book_id"], name: "index_bookshelf_entries_on_book_id"
    t.index ["bookshelf_id", "position"], name: "index_bookshelf_entries_on_bookshelf_id_and_position"
    t.index ["bookshelf_id"], name: "index_bookshelf_entries_on_bookshelf_id"
    t.index ["user_book_id"], name: "index_bookshelf_entries_on_user_book_id", unique: true
    t.index ["user_id", "book_id"], name: "index_bookshelf_entries_on_user_id_and_book_id", unique: true
    t.index ["user_id"], name: "index_bookshelf_entries_on_user_id"
  end

  create_table "bookshelves", force: :cascade do |t|
    t.string "color_key", default: "stone", null: false
    t.datetime "created_at", null: false
    t.boolean "is_default", default: false, null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.string "visibility", default: "public", null: false
    t.index ["user_id", "name"], name: "index_bookshelves_on_user_id_and_name", unique: true
    t.index ["user_id"], name: "index_bookshelves_on_user_id"
    t.index ["user_id"], name: "index_bookshelves_on_user_id_default_unique", unique: true, where: "is_default"
  end

  create_table "classroom_comments", force: :cascade do |t|
    t.bigint "classroom_jjaek_id", null: false
    t.bigint "student_id"
    t.bigint "user_id"
    t.text "content", null: false
    t.integer "edit_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "hidden_at"
    t.index ["classroom_jjaek_id"], name: "index_classroom_comments_on_classroom_jjaek_id"
    t.index ["student_id"], name: "index_classroom_comments_on_student_id"
    t.index ["user_id"], name: "index_classroom_comments_on_user_id"
    t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_comments_one_actor"
  end

  create_table "classroom_jjaek_books", force: :cascade do |t|
    t.bigint "classroom_jjaek_id", null: false
    t.bigint "book_id", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id"], name: "index_classroom_jjaek_books_on_book_id"
    t.index ["classroom_jjaek_id", "book_id"], name: "index_classroom_jjaek_books_on_jjaek_and_book", unique: true
    t.index ["classroom_jjaek_id", "position"], name: "index_classroom_jjaek_books_on_jjaek_and_position", unique: true
    t.check_constraint "\"position\" >= 0 AND \"position\" <= 4", name: "classroom_jjaek_books_position_range"
  end

  create_table "classroom_jjaek_tags", force: :cascade do |t|
    t.bigint "classroom_jjaek_id", null: false
    t.string "name", limit: 199, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["classroom_jjaek_id", "name"], name: "index_classroom_jjaek_tags_on_classroom_jjaek_id_and_name", unique: true
    t.index ["name", "classroom_jjaek_id"], name: "index_classroom_jjaek_tags_on_name_and_classroom_jjaek_id"
  end

  create_table "classroom_jjaeks", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.bigint "student_id"
    t.bigint "user_id"
    t.text "content"
    t.datetime "deleted_at"
    t.datetime "content_edited_at"
    t.integer "edit_version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "target_user_id"
    t.bigint "target_student_id"
    t.datetime "hidden_at"
    t.bigint "teacher_assignment_version"
    t.index ["classroom_id", "created_at", "id"], name: "index_classroom_jjaeks_on_classroom_id_and_created_at_and_id"
    t.index ["student_id"], name: "index_classroom_jjaeks_on_student_id"
    t.index ["target_student_id"], name: "index_classroom_jjaeks_on_target_student_id"
    t.index ["target_user_id"], name: "index_classroom_jjaeks_on_target_user_id"
    t.index ["user_id"], name: "index_classroom_jjaeks_on_user_id"
    t.check_constraint "(content IS NULL) = (deleted_at IS NOT NULL)", name: "classroom_jjaeks_tombstone_content"
    t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_jjaeks_one_actor"
    t.check_constraint "(target_user_id IS NULL OR student_id IS NOT NULL) AND (target_student_id IS NULL OR user_id IS NOT NULL) AND (target_user_id IS NULL OR target_student_id IS NULL)", name: "classroom_jjaeks_valid_target"
    t.check_constraint "(teacher_assignment_version IS NOT NULL) = (target_user_id IS NOT NULL OR target_student_id IS NOT NULL) AND (teacher_assignment_version IS NULL OR teacher_assignment_version >= 0)", name: "classroom_jjaeks_valid_teacher_assignment_version"
  end

  create_table "classroom_lifecycle_events", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.bigint "teacher_id", null: false
    t.bigint "actor_id"
    t.integer "event_type", null: false
    t.text "detail"
    t.string "cause"
    t.datetime "created_at", null: false
    t.bigint "previous_teacher_id"
    t.bigint "previous_teacher_assignment_version"
    t.bigint "teacher_assignment_version"
    t.string "transfer_authority"
    t.bigint "transfer_request_id"
    t.string "classroom_name"
    t.bigint "suspension_event_id"
    t.index ["actor_id"], name: "index_classroom_lifecycle_events_on_actor_id"
    t.index ["classroom_id"], name: "index_classroom_lifecycle_events_on_classroom_id"
    t.index ["previous_teacher_id"], name: "index_classroom_lifecycle_events_on_previous_teacher_id"
    t.index ["suspension_event_id"], name: "index_classroom_lifecycle_events_on_suspension_event_id", unique: true
    t.index ["teacher_id"], name: "index_classroom_lifecycle_events_on_teacher_id"
    t.index ["transfer_request_id", "event_type"], name: "index_classroom_lifecycle_events_on_request_and_type", unique: true
    t.check_constraint "(event_type = 13) = (suspension_event_id IS NOT NULL)", name: "classroom_lifecycle_events_restoration_request_suspension"
    t.check_constraint "(event_type = ANY (ARRAY[0, 1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 13])) AND actor_id IS NOT NULL OR event_type = 7 AND actor_id IS NULL OR event_type = 12", name: "classroom_lifecycle_events_valid_actor"
    t.check_constraint "(transfer_request_id IS NULL OR (event_type = ANY (ARRAY[8, 9, 10, 11, 12]))) AND ((event_type <> ALL (ARRAY[9, 10, 11, 12])) OR transfer_request_id IS NOT NULL)", name: "classroom_lifecycle_events_transfer_request_type"
    t.check_constraint "\nCASE\n    WHEN event_type = 8 THEN previous_teacher_id IS NOT NULL AND previous_teacher_id <> teacher_id AND previous_teacher_assignment_version IS NOT NULL AND previous_teacher_assignment_version > 0 AND teacher_assignment_version IS NOT NULL AND teacher_assignment_version = (previous_teacher_assignment_version + 1) AND transfer_authority IS NOT NULL AND (transfer_authority::text = 'platform'::text OR transfer_authority::text = 'classroom'::text AND actor_id = previous_teacher_id)\n    ELSE previous_teacher_id IS NULL AND previous_teacher_assignment_version IS NULL AND teacher_assignment_version IS NULL AND transfer_authority IS NULL\nEND", name: "classroom_lifecycle_events_valid_transfer"
  end

  create_table "classroom_likes", force: :cascade do |t|
    t.bigint "classroom_jjaek_id", null: false
    t.bigint "student_id"
    t.bigint "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["classroom_jjaek_id", "student_id"], name: "index_classroom_likes_on_jjaek_and_student", unique: true, where: "(student_id IS NOT NULL)"
    t.index ["classroom_jjaek_id", "user_id"], name: "index_classroom_likes_on_jjaek_and_user", unique: true, where: "(user_id IS NOT NULL)"
    t.index ["classroom_jjaek_id"], name: "index_classroom_likes_on_classroom_jjaek_id"
    t.index ["student_id"], name: "index_classroom_likes_on_student_id"
    t.index ["user_id"], name: "index_classroom_likes_on_user_id"
    t.check_constraint "(student_id IS NULL) <> (user_id IS NULL)", name: "classroom_likes_one_actor"
  end

  create_table "classroom_transfer_requests", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.bigint "requester_id", null: false
    t.bigint "previous_teacher_id", null: false
    t.bigint "target_teacher_id", null: false
    t.bigint "teacher_assignment_version", null: false
    t.string "authority", null: false
    t.integer "status", default: 0, null: false
    t.bigint "processed_by_id"
    t.datetime "processed_at"
    t.string "cancellation_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "restore_on_acceptance", default: false, null: false
    t.index ["classroom_id"], name: "index_classroom_transfer_requests_on_classroom_id"
    t.index ["classroom_id"], name: "index_classroom_transfer_requests_on_pending_classroom", unique: true, where: "(status = 0)"
    t.index ["previous_teacher_id"], name: "index_classroom_transfer_requests_on_previous_teacher_id"
    t.index ["processed_by_id"], name: "index_classroom_transfer_requests_on_processed_by_id"
    t.index ["requester_id"], name: "index_classroom_transfer_requests_on_requester_id"
    t.index ["target_teacher_id"], name: "index_classroom_transfer_requests_on_target_teacher_id"
    t.check_constraint "NOT restore_on_acceptance OR authority::text = 'platform'::text", name: "classroom_transfer_requests_platform_restoration"
    t.check_constraint "status = 0 AND processed_at IS NULL AND processed_by_id IS NULL AND cancellation_reason IS NULL OR (status = ANY (ARRAY[1, 2])) AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND processed_by_id = target_teacher_id AND cancellation_reason IS NULL OR status = 3 AND processed_at IS NOT NULL AND (cancellation_reason IS NOT NULL OR processed_by_id IS NOT NULL AND processed_by_id = requester_id)", name: "classroom_transfer_requests_valid_processing"
    t.check_constraint "teacher_assignment_version > 0 AND target_teacher_id <> requester_id AND target_teacher_id <> previous_teacher_id AND (authority::text = 'platform'::text OR authority::text = 'classroom'::text AND requester_id = previous_teacher_id)", name: "classroom_transfer_requests_valid_assignment"
  end

  create_table "classrooms", force: :cascade do |t|
    t.bigint "teacher_id", null: false
    t.string "name", null: false
    t.text "description"
    t.string "brand_color", default: "stone", null: false
    t.integer "lifecycle_status", default: 0, null: false
    t.datetime "approved_at"
    t.datetime "operation_suspended_at"
    t.text "operation_suspension_reason"
    t.datetime "closed_at"
    t.text "closure_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "student_login_token"
    t.bigint "session_version", default: 0, null: false
    t.bigint "teacher_assignment_version", default: 1, null: false
    t.datetime "operation_restoration_requested_at"
    t.index ["lifecycle_status", "approved_at"], name: "index_classrooms_on_lifecycle_status_and_approved_at"
    t.index ["student_login_token"], name: "index_classrooms_on_student_login_token", unique: true
    t.index ["teacher_id", "lifecycle_status"], name: "index_classrooms_on_teacher_id_and_lifecycle_status"
    t.index ["teacher_id"], name: "index_classrooms_on_teacher_id"
    t.check_constraint "brand_color::text = ANY (ARRAY['stone'::character varying, 'red'::character varying, 'orange'::character varying, 'amber'::character varying, 'emerald'::character varying, 'teal'::character varying, 'blue'::character varying, 'violet'::character varying]::text[])", name: "classrooms_valid_brand_color"
    t.check_constraint "lifecycle_status = ANY (ARRAY[0, 1, 2, 3, 4])", name: "classrooms_valid_lifecycle_status"
    t.check_constraint "teacher_assignment_version > 0", name: "classrooms_positive_teacher_assignment_version"
  end

  create_table "comments", force: :cascade do |t|
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.bigint "jjaek_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "hidden_at"
    t.bigint "edit_version", default: 0, null: false
    t.index ["hidden_at"], name: "index_comments_on_hidden_at"
    t.index ["jjaek_id"], name: "index_comments_on_jjaek_id"
    t.index ["user_id"], name: "index_comments_on_user_id"
  end

  create_table "follows", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "followee_id", null: false
    t.bigint "follower_id", null: false
    t.datetime "updated_at", null: false
    t.index ["followee_id"], name: "index_follows_on_followee_id"
    t.index ["follower_id", "followee_id"], name: "index_follows_on_follower_id_and_followee_id", unique: true
    t.index ["follower_id"], name: "index_follows_on_follower_id"
  end

  create_table "global_admin_role_changes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.integer "action", null: false
    t.boolean "global_admin_before", null: false
    t.boolean "global_admin_after", null: false
    t.text "reason", null: false
    t.bigint "operator_uid", null: false
    t.string "operator_account", null: false
    t.string "server_hostname", null: false
    t.string "execution_id", null: false
    t.datetime "created_at", null: false
    t.index ["execution_id"], name: "index_global_admin_role_changes_on_execution_id", unique: true
    t.index ["user_id", "created_at", "id"], name: "index_global_admin_role_changes_on_user_and_time"
    t.index ["user_id"], name: "index_global_admin_role_changes_on_user_id"
    t.check_constraint "action = 0 AND global_admin_before = false AND global_admin_after = true OR action = 1 AND global_admin_before = true AND global_admin_after = false", name: "global_admin_role_changes_valid_transition"
  end

  create_table "group_admin_transfer_events", force: :cascade do |t|
    t.bigint "admin_transfer_request_id", null: false
    t.bigint "actor_id", null: false
    t.integer "event_type", null: false
    t.string "authority", null: false
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_group_admin_transfer_events_on_actor_id"
    t.index ["admin_transfer_request_id", "event_type"], name: "index_group_admin_transfer_events_on_request_and_type", unique: true
    t.index ["admin_transfer_request_id"], name: "index_group_admin_transfer_events_on_final_event", unique: true, where: "(event_type <> 0)"
    t.check_constraint "authority::text = ANY (ARRAY['group_admin'::character varying, 'member'::character varying, 'platform'::character varying]::text[])", name: "group_admin_transfer_events_valid_authority"
    t.check_constraint "event_type = ANY (ARRAY[0, 1, 2, 3, 4])", name: "group_admin_transfer_events_valid_type"
  end

  create_table "group_admin_transfer_requests", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "requester_id", null: false
    t.bigint "target_id", null: false
    t.bigint "admin_transfer_version", null: false
    t.integer "status", default: 0, null: false
    t.bigint "processed_by_id"
    t.datetime "processed_at"
    t.string "cancellation_reason"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["group_id"], name: "index_group_admin_transfer_requests_on_group_id"
    t.index ["group_id"], name: "index_group_admin_transfer_requests_on_pending_group", unique: true, where: "(status = 0)"
    t.index ["processed_by_id"], name: "index_group_admin_transfer_requests_on_processed_by_id"
    t.index ["requester_id"], name: "index_group_admin_transfer_requests_on_requester_id"
    t.index ["target_id"], name: "index_group_admin_transfer_requests_on_target_id"
    t.check_constraint "admin_transfer_version >= 0 AND requester_id <> target_id", name: "group_admin_transfer_requests_valid_assignment"
    t.check_constraint "status = 0 AND processed_at IS NULL AND processed_by_id IS NULL AND cancellation_reason IS NULL OR (status = ANY (ARRAY[1, 2])) AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND processed_by_id = target_id AND cancellation_reason IS NULL OR status = 3 AND processed_at IS NOT NULL AND processed_by_id IS NOT NULL AND (cancellation_reason IS NOT NULL OR processed_by_id = requester_id)", name: "group_admin_transfer_requests_valid_processing"
  end

  create_table "group_lifecycle_events", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "actor_id", null: false
    t.integer "event_type", null: false
    t.text "detail"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_group_lifecycle_events_on_actor_id"
    t.index ["group_id", "created_at", "id"], name: "index_group_lifecycle_events_on_group_and_time"
    t.index ["group_id"], name: "index_group_lifecycle_events_on_group_id"
  end

  create_table "group_list_hidings", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "group_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["group_id"], name: "index_group_list_hidings_on_group_id"
    t.index ["user_id", "group_id"], name: "index_group_list_hidings_on_user_id_and_group_id", unique: true
    t.index ["user_id"], name: "index_group_list_hidings_on_user_id"
  end

  create_table "group_member_bans", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["group_id", "user_id"], name: "index_group_member_bans_on_group_id_and_user_id", unique: true
    t.index ["group_id"], name: "index_group_member_bans_on_group_id"
    t.index ["user_id"], name: "index_group_member_bans_on_user_id"
  end

  create_table "group_membership_events", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "user_id", null: false
    t.bigint "actor_id", null: false
    t.integer "event_type", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "admin_transfer_request_id"
    t.index ["actor_id"], name: "index_group_membership_events_on_actor_id"
    t.index ["admin_transfer_request_id"], name: "index_group_membership_events_on_admin_transfer_request_id"
    t.index ["group_id", "created_at", "id"], name: "index_group_membership_events_on_group_and_time"
    t.index ["group_id"], name: "index_group_membership_events_on_group_id"
    t.index ["user_id"], name: "index_group_membership_events_on_user_id"
  end

  create_table "group_membership_removals", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "user_id", null: false
    t.bigint "removed_by_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["group_id", "user_id"], name: "index_group_membership_removals_on_group_id_and_user_id", unique: true
    t.index ["group_id"], name: "index_group_membership_removals_on_group_id"
    t.index ["removed_by_id"], name: "index_group_membership_removals_on_removed_by_id"
    t.index ["user_id"], name: "index_group_membership_removals_on_user_id"
  end

  create_table "group_memberships", force: :cascade do |t|
    t.bigint "group_id", null: false
    t.bigint "user_id", null: false
    t.integer "status", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "moderation_status", default: 0, null: false
    t.integer "position"
    t.index ["group_id", "user_id"], name: "index_group_memberships_on_group_id_and_user_id", unique: true
    t.index ["group_id"], name: "index_group_memberships_on_group_id"
    t.index ["moderation_status"], name: "index_group_memberships_on_moderation_status"
    t.index ["user_id"], name: "index_group_memberships_on_user_id"
  end

  create_table "groups", force: :cascade do |t|
    t.string "name", null: false
    t.text "description"
    t.bigint "group_admin_id", null: false
    t.integer "group_type", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "lifecycle_status", default: 0, null: false
    t.text "application_purpose"
    t.text "closure_reason"
    t.datetime "closed_at"
    t.datetime "operation_suspended_at"
    t.string "brand_color"
    t.bigint "admin_transfer_version", default: 0, null: false
    t.index ["group_admin_id"], name: "index_groups_on_group_admin_id"
    t.index ["lifecycle_status"], name: "index_groups_on_lifecycle_status"
    t.check_constraint "admin_transfer_version >= 0", name: "groups_valid_admin_transfer_version"
    t.check_constraint "brand_color IS NULL OR (brand_color::text = ANY (ARRAY['stone'::character varying, 'red'::character varying, 'orange'::character varying, 'amber'::character varying, 'emerald'::character varying, 'teal'::character varying, 'blue'::character varying, 'violet'::character varying]::text[]))", name: "groups_brand_color_allowed"
  end

  create_table "jjaek_book_attachments", force: :cascade do |t|
    t.bigint "jjaek_id", null: false
    t.bigint "book_id", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "visible_on_tombstone", default: false, null: false
    t.index ["book_id"], name: "index_jjaek_book_attachments_on_book_id"
    t.index ["jjaek_id", "book_id"], name: "index_jjaek_book_attachments_on_jjaek_id_and_book_id", unique: true
    t.index ["jjaek_id", "position"], name: "index_jjaek_book_attachments_on_jjaek_id_and_position", unique: true
    t.index ["jjaek_id"], name: "index_jjaek_book_attachments_on_jjaek_id"
    t.check_constraint "\"position\" >= 0", name: "jjaek_book_attachment_position"
  end

  create_table "jjaek_photo_uploads", force: :cascade do |t|
    t.bigint "user_id"
    t.bigint "blob_id"
    t.date "uploaded_on", null: false
    t.bigint "byte_size", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["blob_id"], name: "index_jjaek_photo_uploads_on_blob_id", unique: true
    t.index ["user_id", "uploaded_on"], name: "index_jjaek_photo_uploads_on_user_id_and_uploaded_on"
    t.index ["user_id"], name: "index_jjaek_photo_uploads_on_user_id"
  end

  create_table "jjaek_tags", force: :cascade do |t|
    t.bigint "jjaek_id", null: false
    t.bigint "tag_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jjaek_id", "tag_id"], name: "index_jjaek_tags_on_jjaek_id_and_tag_id", unique: true
    t.index ["jjaek_id"], name: "index_jjaek_tags_on_jjaek_id"
    t.index ["tag_id"], name: "index_jjaek_tags_on_tag_id"
  end

  create_table "jjaeks", force: :cascade do |t|
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.bigint "quoted_jjaek_id"
    t.string "quoted_source_author_name"
    t.datetime "quoted_source_deleted_at"
    t.string "quoted_source_kind"
    t.bigint "target_user_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.integer "visibility", default: 0, null: false
    t.bigint "group_id"
    t.datetime "content_edited_at"
    t.datetime "deleted_at"
    t.datetime "hidden_at"
    t.string "legacy_source_kind"
    t.bigint "edit_version", default: 0, null: false
    t.index ["created_at"], name: "index_jjaeks_on_created_at"
    t.index ["group_id"], name: "index_jjaeks_on_group_id"
    t.index ["hidden_at"], name: "index_jjaeks_on_hidden_at"
    t.index ["quoted_jjaek_id"], name: "index_jjaeks_on_quoted_jjaek_id"
    t.index ["quoted_source_deleted_at"], name: "index_jjaeks_on_quoted_source_deleted_at"
    t.index ["target_user_id"], name: "index_jjaeks_on_target_user_id"
    t.index ["user_id", "quoted_jjaek_id", "group_id"], name: "index_jjaeks_on_group_requote_unique", unique: true, where: "((quoted_jjaek_id IS NOT NULL) AND (group_id IS NOT NULL))"
    t.index ["user_id", "quoted_jjaek_id"], name: "index_jjaeks_on_personal_requote_unique", unique: true, where: "((quoted_jjaek_id IS NOT NULL) AND (group_id IS NULL))"
    t.index ["user_id"], name: "index_jjaeks_on_user_id"
    t.check_constraint "legacy_source_kind::text = ANY (ARRAY['book'::character varying, 'recommendation'::character varying]::text[])", name: "jjaek_legacy_source_kind"
  end

  create_table "likes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "jjaek_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["jjaek_id"], name: "index_likes_on_jjaek_id"
    t.index ["user_id", "jjaek_id"], name: "index_likes_on_user_id_and_jjaek_id", unique: true
    t.index ["user_id"], name: "index_likes_on_user_id"
  end

  create_table "moderation_actions", force: :cascade do |t|
    t.string "target_type", null: false
    t.bigint "target_id", null: false
    t.bigint "actor_id", null: false
    t.integer "action_type", null: false
    t.text "public_reason", null: false
    t.text "internal_note"
    t.bigint "reversal_of_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "membership_group_id"
    t.bigint "membership_user_id"
    t.string "moderation_authority"
    t.index ["action_type"], name: "index_moderation_actions_on_action_type"
    t.index ["actor_id"], name: "index_moderation_actions_on_actor_id"
    t.index ["membership_group_id", "created_at", "id"], name: "index_moderation_actions_on_membership_group_and_time"
    t.index ["reversal_of_id"], name: "index_moderation_actions_on_unique_reversal", unique: true, where: "(reversal_of_id IS NOT NULL)"
    t.index ["target_type", "target_id", "created_at"], name: "index_moderation_actions_on_target_and_created_at"
  end

  create_table "notifications", force: :cascade do |t|
    t.integer "action", null: false
    t.bigint "actor_id"
    t.datetime "created_at", null: false
    t.bigint "notifiable_id", null: false
    t.string "notifiable_type", null: false
    t.datetime "read_at"
    t.bigint "recipient_id"
    t.datetime "updated_at", null: false
    t.bigint "recipient_student_id"
    t.bigint "actor_student_id"
    t.index ["actor_id"], name: "index_notifications_on_actor_id"
    t.index ["actor_student_id"], name: "index_notifications_on_actor_student_id"
    t.index ["notifiable_id", "recipient_id"], name: "index_notifications_on_announcement_recipient", unique: true, where: "(((notifiable_type)::text = 'Announcement'::text) AND (action = 37))"
    t.index ["notifiable_id", "recipient_id"], name: "index_notifications_on_classroom_automatic_closure_recipient", unique: true, where: "(((notifiable_type)::text = 'ClassroomLifecycleEvent'::text) AND (action = 45))"
    t.index ["notifiable_id", "recipient_id"], name: "index_notifications_on_classroom_transfer_auto_cancel_recipient", unique: true, where: "(((notifiable_type)::text = 'ClassroomLifecycleEvent'::text) AND (action = 56))"
    t.index ["notifiable_id", "recipient_id"], name: "index_notifications_on_group_transfer_auto_cancel_recipient", unique: true, where: "(((notifiable_type)::text = 'GroupAdminTransferEvent'::text) AND (action = 62))"
    t.index ["notifiable_type", "notifiable_id"], name: "index_notifications_on_notifiable"
    t.index ["recipient_id", "actor_id", "action", "notifiable_type", "notifiable_id"], name: "index_notifications_on_unique_event", unique: true
    t.index ["recipient_id", "read_at", "created_at"], name: "index_notifications_on_recipient_id_and_read_at_and_created_at"
    t.index ["recipient_id", "recipient_student_id", "actor_id", "actor_student_id", "action", "notifiable_type", "notifiable_id"], name: "index_notifications_on_unique_student_event", unique: true, where: "((recipient_student_id IS NOT NULL) OR (actor_student_id IS NOT NULL))", nulls_not_distinct: true
    t.index ["recipient_id"], name: "index_notifications_on_recipient_id"
    t.index ["recipient_student_id", "read_at", "created_at"], name: "index_notifications_on_student_recipient_and_read_at", where: "(recipient_student_id IS NOT NULL)"
    t.check_constraint "(recipient_id IS NULL OR actor_id IS NULL OR recipient_id <> actor_id OR notifiable_type::text = 'Announcement'::text AND action = 37) AND (recipient_student_id IS NULL OR actor_student_id IS NULL OR recipient_student_id <> actor_student_id)", name: "notifications_no_self_notification"
    t.check_constraint "(recipient_id IS NULL) <> (recipient_student_id IS NULL)", name: "notifications_one_recipient"
    t.check_constraint "\nCASE\n    WHEN notifiable_type::text = 'ClassroomLifecycleEvent'::text AND (action = ANY (ARRAY[45, 56])) OR notifiable_type::text = 'GroupAdminTransferEvent'::text AND action = 62 THEN actor_id IS NULL AND actor_student_id IS NULL\n    ELSE (actor_id IS NULL) <> (actor_student_id IS NULL)\nEND", name: "notifications_valid_actor"
  end

  create_table "registration_invitations", force: :cascade do |t|
    t.string "email", null: false
    t.string "token_digest", null: false
    t.datetime "expires_at", null: false
    t.datetime "consumed_at"
    t.datetime "canceled_at"
    t.bigint "invited_by_id", null: false
    t.bigint "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_pending_registration_invitations_on_email", unique: true, where: "((consumed_at IS NULL) AND (canceled_at IS NULL))"
    t.index ["invited_by_id"], name: "index_registration_invitations_on_invited_by_id"
    t.index ["token_digest"], name: "index_registration_invitations_on_token_digest", unique: true
    t.index ["user_id"], name: "index_registration_invitations_on_user_id"
    t.check_constraint "NOT (consumed_at IS NOT NULL AND canceled_at IS NOT NULL)", name: "registration_invitations_single_terminal_state"
    t.check_constraint "consumed_at IS NULL AND user_id IS NULL OR consumed_at IS NOT NULL AND (user_id IS NOT NULL OR email::text = (('withdrawn-invitation-'::text || id::text) || '@users.invalid'::text))", name: "registration_invitations_user_when_consumed"
  end

  create_table "sticker_definitions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_sticker_definitions_on_key", unique: true
  end

  create_table "student_book_activities", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "book_id", null: false
    t.bigint "student_bookshelf_entry_id"
    t.string "action", null: false
    t.jsonb "metadata", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id", "created_at", "id"], name: "index_student_book_activities_on_book_and_recency"
    t.index ["student_bookshelf_entry_id"], name: "index_student_book_activities_on_student_bookshelf_entry_id"
    t.index ["student_id", "created_at", "id"], name: "index_student_book_activities_on_student_and_recency"
    t.check_constraint "action::text = ANY (ARRAY['added_to_shelf'::character varying, 'status_changed'::character varying, 'status_cleared'::character varying, 'sticker_added'::character varying, 'sticker_removed'::character varying, 'bookshelf_entry_updated'::character varying]::text[])", name: "student_book_activities_valid_action"
    t.check_constraint "jsonb_typeof(metadata) = 'object'::text", name: "student_book_activities_object_metadata"
  end

  create_table "student_book_stickers", force: :cascade do |t|
    t.bigint "student_book_id", null: false
    t.bigint "sticker_definition_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["sticker_definition_id"], name: "index_student_book_stickers_on_sticker_definition_id"
    t.index ["student_book_id", "sticker_definition_id"], name: "index_student_book_stickers_on_book_and_sticker", unique: true
  end

  create_table "student_books", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "book_id", null: false
    t.integer "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id"], name: "index_student_books_on_book_id"
    t.index ["id", "student_id", "book_id"], name: "index_student_books_on_id_and_student_id_and_book_id", unique: true
    t.index ["student_id", "book_id"], name: "index_student_books_on_student_id_and_book_id", unique: true
    t.check_constraint "status = ANY (ARRAY[0, 1, 2])", name: "student_books_valid_status"
  end

  create_table "student_bookshelf_entries", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "book_id", null: false
    t.bigint "student_bookshelf_id", null: false
    t.bigint "student_book_id", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id"], name: "index_student_bookshelf_entries_on_book_id"
    t.index ["id", "student_id", "book_id"], name: "index_student_bookshelf_entries_on_id_student_book", unique: true
    t.index ["student_book_id"], name: "index_student_bookshelf_entries_on_student_book_id", unique: true
    t.index ["student_bookshelf_id", "position", "id"], name: "index_student_bookshelf_entries_on_shelf_and_order"
    t.index ["student_id", "book_id"], name: "index_student_bookshelf_entries_on_student_id_and_book_id", unique: true
    t.check_constraint "\"position\" > 0", name: "student_bookshelf_entries_positive_position"
  end

  create_table "student_bookshelves", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.string "name", null: false
    t.boolean "is_default", default: false, null: false
    t.string "color_key", default: "stone", null: false
    t.integer "position", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "student_id"], name: "index_student_bookshelves_on_id_and_student_id", unique: true
    t.index ["student_id", "name"], name: "index_student_bookshelves_on_student_id_and_name", unique: true
    t.index ["student_id"], name: "index_student_bookshelves_on_default_student", unique: true, where: "is_default"
    t.check_constraint "color_key::text = ANY (ARRAY['stone'::character varying, 'red'::character varying, 'orange'::character varying, 'yellow'::character varying, 'green'::character varying, 'blue'::character varying, 'purple'::character varying, 'pink'::character varying]::text[])", name: "student_bookshelves_valid_color"
    t.check_constraint "is_default AND \"position\" = 0 AND name::text = '내 책장'::text AND color_key::text = 'stone'::text OR NOT is_default AND \"position\" > 0 AND name::text <> '내 책장'::text", name: "student_bookshelves_default_and_position"
  end

  create_table "student_login_attempts", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.bigint "student_id"
    t.string "scope_key", null: false
    t.integer "failure_count", default: 0, null: false
    t.boolean "blocked", default: false, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["classroom_id", "scope_key"], name: "index_student_login_attempts_on_classroom_id_and_scope_key", unique: true
    t.index ["classroom_id"], name: "index_student_login_attempts_on_classroom_id"
    t.index ["student_id"], name: "index_student_login_attempts_on_student_id"
  end

  create_table "student_management_events", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.bigint "student_id"
    t.bigint "actor_id"
    t.bigint "actor_student_id"
    t.string "event_type", null: false
    t.bigint "student_ids", default: [], null: false, array: true
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_student_management_events_on_actor_id"
    t.index ["actor_student_id"], name: "index_student_management_events_on_actor_student_id"
    t.index ["classroom_id"], name: "index_student_management_events_on_classroom_id"
    t.index ["student_id"], name: "index_student_management_events_on_student_id"
    t.check_constraint "(actor_id IS NULL) <> (actor_student_id IS NULL)", name: "student_management_event_requires_one_actor"
  end

  create_table "students", force: :cascade do |t|
    t.bigint "classroom_id", null: false
    t.string "name", null: false
    t.integer "student_number", null: false
    t.string "avatar_key", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "student_pin", null: false
    t.bigint "session_version", default: 0, null: false
    t.index ["classroom_id", "student_number"], name: "index_students_on_active_classroom_number", unique: true, where: "active"
    t.index ["classroom_id"], name: "index_students_on_classroom_id"
    t.check_constraint "student_number > 0", name: "students_positive_number"
  end

  create_table "tags", force: :cascade do |t|
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_tags_on_name", unique: true
  end

  create_table "teacher_qualification_changes", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "actor_id", null: false
    t.integer "action", null: false
    t.text "reason"
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_teacher_qualification_changes_on_actor_id"
    t.index ["user_id"], name: "index_teacher_qualification_changes_on_user_id"
    t.check_constraint "action = ANY (ARRAY[0, 1])", name: "teacher_qualification_changes_valid_action"
  end

  create_table "user_book_stickers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "sticker_definition_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_book_id", null: false
    t.index ["sticker_definition_id"], name: "index_user_book_stickers_on_sticker_definition_id"
    t.index ["user_book_id", "sticker_definition_id"], name: "index_user_book_stickers_on_book_and_sticker", unique: true
  end

  create_table "user_books", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "book_id", null: false
    t.integer "status"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["book_id"], name: "index_user_books_on_book_id"
    t.index ["id", "user_id", "book_id"], name: "index_user_books_on_id_and_user_id_and_book_id", unique: true
    t.index ["user_id", "book_id"], name: "index_user_books_on_user_id_and_book_id", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "default_avatar_index"
    t.string "email", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "name", null: false
    t.datetime "remember_created_at"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.datetime "updated_at", null: false
    t.boolean "global_admin", default: false, null: false
    t.datetime "withdrawn_at"
    t.datetime "suspended_at"
    t.boolean "accepts_book_friend_requests", default: true, null: false
    t.boolean "accepts_group_invitations", default: true, null: false
    t.boolean "allows_new_followers", default: true, null: false
    t.string "handle"
    t.datetime "terms_accepted_at"
    t.string "terms_version"
    t.boolean "teacher", default: false, null: false
    t.index "lower((handle)::text)", name: "index_users_on_lower_handle", unique: true, where: "(handle IS NOT NULL)"
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["global_admin"], name: "index_users_on_single_global_admin", unique: true, where: "global_admin"
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["suspended_at"], name: "index_users_on_suspended_at"
    t.index ["withdrawn_at"], name: "index_users_on_withdrawn_at"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "announcement_deliveries", "announcements"
  add_foreign_key "announcement_deliveries", "users", column: "recipient_id"
  add_foreign_key "announcements", "groups"
  add_foreign_key "announcements", "users", column: "author_id"
  add_foreign_key "book_activities", "books"
  add_foreign_key "book_activities", "bookshelf_entries", on_delete: :nullify
  add_foreign_key "book_activities", "users"
  add_foreign_key "book_friendships", "users", column: "addressee_id"
  add_foreign_key "book_friendships", "users", column: "requester_id"
  add_foreign_key "book_note_images", "active_storage_blobs", column: "blob_id"
  add_foreign_key "book_note_images", "book_notes", on_delete: :nullify
  add_foreign_key "book_note_images", "user_books", on_delete: :nullify
  add_foreign_key "book_note_images", "users", on_delete: :nullify
  add_foreign_key "book_notes", "user_books"
  add_foreign_key "bookshelf_entries", "books"
  add_foreign_key "bookshelf_entries", "bookshelves"
  add_foreign_key "bookshelf_entries", "user_books", column: ["user_book_id", "user_id", "book_id"], primary_key: ["id", "user_id", "book_id"], name: "fk_bookshelf_entries_matching_user_book"
  add_foreign_key "bookshelf_entries", "users"
  add_foreign_key "bookshelves", "users"
  add_foreign_key "classroom_comments", "classroom_jjaeks"
  add_foreign_key "classroom_comments", "students"
  add_foreign_key "classroom_comments", "users"
  add_foreign_key "classroom_jjaek_books", "books"
  add_foreign_key "classroom_jjaek_books", "classroom_jjaeks"
  add_foreign_key "classroom_jjaek_tags", "classroom_jjaeks"
  add_foreign_key "classroom_jjaeks", "classrooms"
  add_foreign_key "classroom_jjaeks", "students"
  add_foreign_key "classroom_jjaeks", "students", column: "target_student_id"
  add_foreign_key "classroom_jjaeks", "users"
  add_foreign_key "classroom_jjaeks", "users", column: "target_user_id"
  add_foreign_key "classroom_lifecycle_events", "classroom_lifecycle_events", column: "suspension_event_id"
  add_foreign_key "classroom_lifecycle_events", "classroom_transfer_requests", column: "transfer_request_id"
  add_foreign_key "classroom_lifecycle_events", "classrooms"
  add_foreign_key "classroom_lifecycle_events", "users", column: "actor_id"
  add_foreign_key "classroom_lifecycle_events", "users", column: "previous_teacher_id"
  add_foreign_key "classroom_lifecycle_events", "users", column: "teacher_id"
  add_foreign_key "classroom_likes", "classroom_jjaeks"
  add_foreign_key "classroom_likes", "students"
  add_foreign_key "classroom_likes", "users"
  add_foreign_key "classroom_transfer_requests", "classrooms"
  add_foreign_key "classroom_transfer_requests", "users", column: "previous_teacher_id"
  add_foreign_key "classroom_transfer_requests", "users", column: "processed_by_id"
  add_foreign_key "classroom_transfer_requests", "users", column: "requester_id"
  add_foreign_key "classroom_transfer_requests", "users", column: "target_teacher_id"
  add_foreign_key "classrooms", "users", column: "teacher_id"
  add_foreign_key "comments", "jjaeks"
  add_foreign_key "comments", "users"
  add_foreign_key "follows", "users", column: "followee_id"
  add_foreign_key "follows", "users", column: "follower_id"
  add_foreign_key "global_admin_role_changes", "users"
  add_foreign_key "group_admin_transfer_events", "group_admin_transfer_requests", column: "admin_transfer_request_id", on_delete: :cascade
  add_foreign_key "group_admin_transfer_events", "users", column: "actor_id"
  add_foreign_key "group_admin_transfer_requests", "groups"
  add_foreign_key "group_admin_transfer_requests", "users", column: "processed_by_id"
  add_foreign_key "group_admin_transfer_requests", "users", column: "requester_id"
  add_foreign_key "group_admin_transfer_requests", "users", column: "target_id"
  add_foreign_key "group_lifecycle_events", "groups"
  add_foreign_key "group_lifecycle_events", "users", column: "actor_id"
  add_foreign_key "group_list_hidings", "groups"
  add_foreign_key "group_list_hidings", "users"
  add_foreign_key "group_member_bans", "groups"
  add_foreign_key "group_member_bans", "users"
  add_foreign_key "group_membership_events", "group_admin_transfer_requests", column: "admin_transfer_request_id"
  add_foreign_key "group_membership_events", "groups"
  add_foreign_key "group_membership_events", "users"
  add_foreign_key "group_membership_events", "users", column: "actor_id"
  add_foreign_key "group_membership_removals", "groups"
  add_foreign_key "group_membership_removals", "users"
  add_foreign_key "group_membership_removals", "users", column: "removed_by_id"
  add_foreign_key "group_memberships", "groups"
  add_foreign_key "group_memberships", "users"
  add_foreign_key "groups", "users", column: "group_admin_id"
  add_foreign_key "jjaek_book_attachments", "books"
  add_foreign_key "jjaek_book_attachments", "jjaeks"
  add_foreign_key "jjaek_photo_uploads", "active_storage_blobs", column: "blob_id", on_delete: :nullify
  add_foreign_key "jjaek_photo_uploads", "users", on_delete: :nullify
  add_foreign_key "jjaek_tags", "jjaeks"
  add_foreign_key "jjaek_tags", "tags"
  add_foreign_key "jjaeks", "groups"
  add_foreign_key "jjaeks", "jjaeks", column: "quoted_jjaek_id"
  add_foreign_key "jjaeks", "users"
  add_foreign_key "jjaeks", "users", column: "target_user_id"
  add_foreign_key "likes", "jjaeks"
  add_foreign_key "likes", "users"
  add_foreign_key "moderation_actions", "moderation_actions", column: "reversal_of_id"
  add_foreign_key "moderation_actions", "users", column: "actor_id"
  add_foreign_key "notifications", "students", column: "actor_student_id"
  add_foreign_key "notifications", "students", column: "recipient_student_id"
  add_foreign_key "notifications", "users", column: "actor_id"
  add_foreign_key "notifications", "users", column: "recipient_id"
  add_foreign_key "registration_invitations", "users"
  add_foreign_key "registration_invitations", "users", column: "invited_by_id"
  add_foreign_key "student_book_activities", "books"
  add_foreign_key "student_book_activities", "student_bookshelf_entries", column: ["student_bookshelf_entry_id", "student_id", "book_id"], primary_key: ["id", "student_id", "book_id"], name: "fk_student_activities_matching_entry"
  add_foreign_key "student_book_activities", "students", on_delete: :cascade
  add_foreign_key "student_book_stickers", "sticker_definitions", on_delete: :cascade
  add_foreign_key "student_book_stickers", "student_books", on_delete: :cascade
  add_foreign_key "student_books", "books"
  add_foreign_key "student_books", "students", on_delete: :cascade
  add_foreign_key "student_bookshelf_entries", "books"
  add_foreign_key "student_bookshelf_entries", "student_books", column: ["student_book_id", "student_id", "book_id"], primary_key: ["id", "student_id", "book_id"], name: "fk_student_entries_matching_book"
  add_foreign_key "student_bookshelf_entries", "student_bookshelves", column: ["student_bookshelf_id", "student_id"], primary_key: ["id", "student_id"], name: "fk_student_entries_matching_shelf"
  add_foreign_key "student_bookshelf_entries", "students", on_delete: :cascade
  add_foreign_key "student_bookshelves", "students", on_delete: :cascade
  add_foreign_key "student_login_attempts", "classrooms"
  add_foreign_key "student_login_attempts", "students"
  add_foreign_key "student_management_events", "classrooms"
  add_foreign_key "student_management_events", "students"
  add_foreign_key "student_management_events", "students", column: "actor_student_id"
  add_foreign_key "student_management_events", "users", column: "actor_id"
  add_foreign_key "students", "classrooms"
  add_foreign_key "teacher_qualification_changes", "users"
  add_foreign_key "teacher_qualification_changes", "users", column: "actor_id"
  add_foreign_key "user_book_stickers", "sticker_definitions"
  add_foreign_key "user_book_stickers", "user_books"
  add_foreign_key "user_books", "books"
  add_foreign_key "user_books", "users"
end
