require "rails_helper"
require Rails.root.join("db/migrate/20260501090000_create_book_activities")
require Rails.root.join("db/migrate/20261120000000_move_reading_records_to_user_books")
require Rails.root.join("db/migrate/20261122000000_enforce_bookshelf_entry_user_book_match")

RSpec.describe "Reading record migrations" do
  # Let the Rails migrator own the transaction in the rollback examples.
  self.use_transactional_tests = false

  let(:entries) { historical_model(:bookshelf_entries) }
  let(:user_books) { historical_model(:user_books) }
  let(:move_reading_records) { MoveReadingRecordsToUserBooks.new("MoveReadingRecordsToUserBooks", 20261120000000) }

  around do |example|
    ActiveRecord::Base.connection_pool.with_connection do |connection|
      @connection = connection
      @schema = "historical_reading_records_#{SecureRandom.hex(6)}"
      original_path = connection.schema_search_path
      connection.create_schema(@schema)
      begin
        connection.schema_search_path = @schema
        create_historical_schema
        example.run
      ensure
        connection.schema_search_path = original_path
        connection.execute("DROP SCHEMA #{connection.quote_column_name(@schema)} CASCADE")
        connection.schema_cache.clear!
      end
    end
  end

  describe MoveReadingRecordsToUserBooks do
    it "transfers every reading record and sticker while preserving placements and activity history" do
      legacy_stickers = historical_model(:bookshelf_entry_stickers)
      activities = historical_model(:book_activities)
      definitions = historical_model(:sticker_definitions)
      created_at = Time.utc(2026, 11, 10, 9)
      updated_at = Time.utc(2026, 11, 12, 11)
      [
        [ 1, 11, 21, 0, 9 ],
        [ 1, 12, 23, 1, 4 ],
        [ 2, 11, 22, 2, 7 ],
        [ 2, 12, 22, nil, 2 ]
      ].each_with_index do |(user_id, book_id, bookshelf_id, status, position), index|
        entries.create!(id: 101 + index, user_id:, book_id:, bookshelf_id:, status:, position:,
          created_at: created_at + index.hours, updated_at: updated_at + index.hours)
      end
      favorite = definitions.create!(key: "favorite", name: "Favorite", created_at:, updated_at:)
      memorable = definitions.create!(key: "memorable", name: "Memorable", created_at:, updated_at:)
      legacy_stickers.create!(bookshelf_entry_id: 101, sticker_definition_id: favorite.id, created_at:, updated_at:)
      legacy_stickers.create!(bookshelf_entry_id: 101, sticker_definition_id: memorable.id, created_at:, updated_at:)
      legacy_stickers.create!(bookshelf_entry_id: 103, sticker_definition_id: favorite.id, created_at:, updated_at:)
      removed_activity = activities.create!(user_id: 1, book_id: 11, bookshelf_entry_id: 101,
        action: "status_changed", metadata: { "status" => "wish" }, created_at:, updated_at:)
      activities.create!(user_id: 2, book_id: 11, bookshelf_entry_id: 103,
        action: "sticker_added", metadata: { "sticker" => "favorite" }, created_at:, updated_at:)
      activities.create!(user_id: 2, book_id: 12, action: "added_to_shelf", created_at:, updated_at:)

      original_entries = entries.order(:id).map(&:attributes)
      original_stickers = legacy_stickers.order(:id).map(&:attributes)
      original_activities = activities.order(:id).map(&:attributes)
      original_definitions = definitions.order(:id).map(&:attributes)

      run_up(move_reading_records)
      entries.reset_column_information
      stickers = historical_model(:user_book_stickers)

      reading_records = user_books.all.index_by(&:id)
      expect(reading_records.size).to eq(original_entries.size)
      migrated_entries = entries.order(:id).to_a
      expect(migrated_entries.map { |entry| entry.attributes.except("user_book_id") })
        .to eq(original_entries.map { |entry| entry.except("status") })
      reading_record_attributes = %w[user_id book_id status created_at updated_at]
      expect(migrated_entries.map(&:user_book_id).uniq.size).to eq(original_entries.size)
      linked_records = migrated_entries.map do |entry|
        reading_records.fetch(entry.user_book_id).attributes.slice(*reading_record_attributes)
      end
      expect(linked_records).to eq(original_entries.map { |entry| entry.slice(*reading_record_attributes) })

      reading_record_ids = migrated_entries.to_h { |entry| [ entry.id, entry.user_book_id ] }
      linked_stickers = original_stickers.map do |sticker|
        user_book_id = reading_record_ids.fetch(sticker.fetch("bookshelf_entry_id"))
        sticker.except("bookshelf_entry_id").merge("user_book_id" => user_book_id)
      end
      expect(stickers.order(:id).map(&:attributes)).to eq(linked_stickers)
      expect(definitions.order(:id).map(&:attributes)).to eq(original_definitions)
      expect(activities.order(:id).map(&:attributes)).to eq(original_activities)

      saved_reading_records = user_books.order(:id).map(&:attributes)
      saved_stickers = stickers.order(:id).map(&:attributes)
      entries.find(101).delete

      expected_activities = original_activities.map do |activity|
        activity["id"] == removed_activity.id ? activity.merge("bookshelf_entry_id" => nil) : activity
      end
      expect(activities.order(:id).map(&:attributes)).to eq(expected_activities)
      expect(user_books.order(:id).map(&:attributes)).to eq(saved_reading_records)
      expect(stickers.order(:id).map(&:attributes)).to eq(saved_stickers)
    end

    it "declares the migration irreversible" do
      run_up(move_reading_records)

      expect { move_reading_records.suppress_messages { move_reading_records.migrate(:down) } }
        .to raise_error(ActiveRecord::IrreversibleMigration, /Reading records can outlive their bookshelf entries/)
    end
  end

  describe EnforceBookshelfEntryUserBookMatch do
    let(:enforce_match) { described_class.new("EnforceBookshelfEntryUserBookMatch", 20261122000000) }
    let(:constraint_name) { described_class::FOREIGN_KEY_NAME }
    let(:entry) { entries.find(101) }

    before do
      entries.create!(id: 101, user_id: 1, book_id: 11, bookshelf_id: 21, position: 3, status: 1)
      run_up(move_reading_records)
      entries.reset_column_information
    end

    it "validates the composite foreign key and rejects mismatched links at the database" do
      original = entry.attributes
      wrong_user = user_books.create!(user_id: 2, book_id: entry.book_id)
      wrong_book = user_books.create!(user_id: entry.user_id, book_id: 12)

      run_up(enforce_match)

      foreign_key = @connection.foreign_keys(:bookshelf_entries).select { |key| key.to_table == "user_books" }.sole
      expect(foreign_key.name).to eq(constraint_name)
      expect(foreign_key.column).to eq(%w[user_book_id user_id book_id])
      expect(foreign_key.primary_key).to eq(%w[id user_id book_id])
      expect(foreign_key.validated?).to be(true)

      [ wrong_user, wrong_book ].each do |wrong_record|
        expect { entry.update!(user_book_id: wrong_record.id) }
          .to raise_error(ActiveRecord::InvalidForeignKey, /#{constraint_name}/)
        expect(entry.reload.attributes).to eq(original)
      end
    end

    { user_id: 2, book_id: 12 }.each do |column, different_id|
      it "rolls back the migration when the existing #{column} does not match" do
        wrong_record = user_books.create!(entry.attributes.slice("user_id", "book_id").symbolize_keys.merge(column => different_id))
        entry.update!(user_book_id: wrong_record.id)
        original = entry.attributes
        original_indexes = @connection.indexes(:user_books).map(&:name)
        original_foreign_keys = @connection.foreign_keys(:bookshelf_entries)

        expect { run_up(enforce_match) }.to raise_error(StandardError) do |error|
          expect(error.cause).to be_a(ActiveRecord::MigrationError)
          expect(error.cause.message).to include("BookshelfEntry and UserBook do not match")
        end

        expect(@connection.indexes(:user_books).map(&:name)).to match_array(original_indexes)
        expect(@connection.foreign_keys(:bookshelf_entries)).to match_array(original_foreign_keys)
        expect(@connection.pool.schema_migration.integer_versions).to eq([ move_reading_records.version ])
        expect(entry.reload.attributes).to eq(original)
      end
    end
  end

  def run_up(migration)
    pool = @connection.pool
    migration.suppress_messages do
      ActiveRecord::Migrator.new(:up, [ migration ], pool.schema_migration, pool.internal_metadata, migration.version).run
    end
  end

  def historical_model(table)
    qualified_name = "#{@schema}.#{table}"
    Class.new(ActiveRecord::Base) { self.table_name = qualified_name }
  end

  def create_historical_schema
    # Users and books are only foreign key targets for these migrations.
    @connection.create_table(:users)
    @connection.create_table(:books)
    @connection.create_table(:bookshelves) do |t|
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.string :visibility, null: false, default: "public"
      t.boolean :is_default, null: false, default: false
      t.string :color_key, null: false, default: "stone"
      t.integer :position, null: false, default: 0
      t.timestamps
      t.index %i[user_id name], unique: true
      t.index :user_id, unique: true, where: "is_default", name: "index_bookshelves_on_user_id_default_unique"
    end
    @connection.create_table(:bookshelf_entries) do |t|
      t.references :user, null: false, foreign_key: true
      t.references :book, null: false, foreign_key: true
      t.references :bookshelf, null: false, foreign_key: true
      t.integer :status
      t.integer :position, null: false
      t.timestamps
      t.index %i[user_id book_id], unique: true
      t.index %i[bookshelf_id position]
    end
    @connection.create_table(:sticker_definitions) do |t|
      t.string :key, null: false
      t.string :name, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
      t.index :key, unique: true
    end
    @connection.create_table(:bookshelf_entry_stickers) do |t|
      t.references :bookshelf_entry, null: false, foreign_key: true
      t.references :sticker_definition, null: false, foreign_key: true
      t.timestamps
      t.index %i[bookshelf_entry_id sticker_definition_id],
        unique: true, name: "index_bookshelf_entry_stickers_on_entry_and_sticker"
    end
    create_activities = CreateBookActivities.new
    create_activities.suppress_messages { create_activities.migrate(:up) }

    @connection.execute("INSERT INTO users (id) VALUES (1), (2)")
    @connection.execute("INSERT INTO books (id) VALUES (11), (12)")
    shelves = historical_model(:bookshelves)
    shelves.create!(id: 21, user_id: 1, name: "First")
    shelves.create!(id: 22, user_id: 2, name: "Second")
    shelves.create!(id: 23, user_id: 1, name: "Another")
  end
end
