require "rails_helper"

RSpec.describe StudentBookshelfEntry, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "student-entry-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together") }
  let(:student) { classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }
  let(:peer) { classroom.students.create!(name: "Peer", student_number: 2, avatar_key: Student::AVATAR_KEYS.first) }
  let(:book) { Book.create!(title: "Novel") }
  let(:other_book) { Book.create!(title: "Poems") }
  let(:sticker) { StickerDefinition.create!(key: "student-library-reading", name: "Recommended") }
  let(:entry) { student.student_bookshelf_entries.create!(book:) }

  it "appends books to the default shelf and creates one matching reading record and addition activity per placement" do
    first = entry
    second = student.student_bookshelf_entries.create!(book: other_book)
    shelf = student.default_bookshelf

    expect(shelf.student_bookshelf_entries.in_position_order).to eq([ first, second ])
    expect([ first.position, second.position ]).to eq([ 1, 2 ])
    expect(first.student_book).to have_attributes(student:, book:, status: nil)
    expect(first.student_book_activities.sole).to have_attributes(student:, book:, action: "added_to_shelf", metadata: {})
    expect(BookActivity.where(book:)).to be_empty
  end

  it "keeps reading state, stickers and detached activities when a book is removed, then reuses the reading record" do
    reading_record = entry.student_book
    addition = entry.student_book_activities.sole
    reading_record.update!(status: :finished)
    reading_record.sticker_definitions << sticker
    change = StudentBookActivity.record_reading_change!(entry, previous_status: nil, previous_sticker_definition_ids: [])
    expect(change.metadata).to eq(
      "from_status" => nil,
      "to_status" => "finished",
      "added_sticker_definition_ids" => [ sticker.id ],
      "added_sticker_names" => [ "Recommended" ],
      "removed_sticker_definition_ids" => [],
      "removed_sticker_names" => []
    )
    expect {
      StudentBookActivity.record_reading_change!(entry, previous_status: "finished", previous_sticker_definition_ids: [ sticker.id ])
    }.not_to change(StudentBookActivity, :count)

    sticker.update!(name: "Renamed")
    entry.destroy!
    expect([ addition.reload, change.reload ]).to all(have_attributes(student_bookshelf_entry_id: nil))
    expect(change.metadata.fetch("added_sticker_names")).to eq([ "Recommended" ])

    shelf = student.student_bookshelves.create!(name: "Favourites", color_key: "green")
    replacement = student.student_bookshelf_entries.create!(student_bookshelf: shelf, book:)
    expect(replacement.student_book).to eq(reading_record)
    expect(reading_record.reload.status).to eq("finished")
    expect(reading_record.sticker_definitions).to contain_exactly(sticker)
    expect(replacement.student_book_activities.sole).to be_added_to_shelf
    expect(addition.reload.student_bookshelf_entry).to be_nil
  end

  it "rejects mismatched owners and books in the model and in composite foreign keys" do
    reading_record = student.student_books.create!(book:)
    peer_record = peer.student_books.create!(book:)
    row = { student_id: student.id, student_book_id: reading_record.id, book_id: book.id,
            student_bookshelf_id: student.default_bookshelf.id, position: 1 }

    [ row.merge(student_bookshelf_id: peer.default_bookshelf.id), row.merge(student_book_id: peer_record.id),
      row.merge(book_id: other_book.id) ].each do |attributes|
      expect(described_class.new(attributes)).to be_invalid
      expect {
        described_class.transaction(requires_new: true) { described_class.insert_all!([ attributes ]) }
      }.to raise_error(ActiveRecord::InvalidForeignKey)
    end
  end

  it "prevents a duplicate reading record, placement across shelves, or sticker in PostgreSQL" do
    reading_record = entry.student_book
    other_shelf = student.student_bookshelves.create!(name: "Novels")
    row = { student_id: student.id, student_book_id: reading_record.id, book_id: book.id,
            student_bookshelf_id: other_shelf.id, position: 1 }

    expect(student.student_books.build(book:)).to be_invalid
    expect {
      StudentBook.transaction(requires_new: true) { StudentBook.insert_all!([ { student_id: student.id, book_id: book.id } ]) }
    }.to raise_error(ActiveRecord::RecordNotUnique)
    expect(described_class.new(row)).to be_invalid
    expect {
      described_class.transaction(requires_new: true) { described_class.insert_all!([ row ]) }
    }.to raise_error(ActiveRecord::RecordNotUnique)

    reading_record.student_book_stickers.create!(sticker_definition: sticker)
    expect(reading_record.student_book_stickers.build(sticker_definition: sticker)).to be_invalid
    expect {
      StudentBookSticker.transaction(requires_new: true) do
        StudentBookSticker.insert_all!([ { student_book_id: reading_record.id, sticker_definition_id: sticker.id } ])
      end
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "rejects invalid status, order, and activity payloads at the database boundary" do
    expect(student.student_books.build(book:, status: :unknown)).to be_invalid
    expect {
      StudentBook.transaction(requires_new: true) do
        StudentBook.insert_all!([ { student_id: student.id, book_id: book.id, status: 9 } ])
      end
    }.to raise_error(ActiveRecord::StatementInvalid, /student_books_valid_status/)

    placement = entry
    expect {
      described_class.transaction(requires_new: true) { described_class.where(id: placement.id).update_all(position: 0) }
    }.to raise_error(ActiveRecord::StatementInvalid, /student_bookshelf_entries_positive_position/)

    row = { student_id: student.id, book_id: book.id, student_bookshelf_entry_id: placement.id, action: "added_to_shelf" }
    [ [ { metadata: [] }, /student_book_activities_object_metadata/ ],
      [ { action: "unknown" }, /student_book_activities_valid_action/ ] ].each do |attributes, constraint|
      expect(StudentBookActivity.new(row.merge(attributes))).to be_invalid
      expect {
        StudentBookActivity.transaction(requires_new: true) { StudentBookActivity.insert_all!([ row.merge(attributes) ]) }
      }.to raise_error(ActiveRecord::StatementInvalid, constraint)
    end

    wrong_owner = row.merge(student_id: peer.id)
    expect(StudentBookActivity.new(wrong_owner)).to be_invalid
    expect {
      StudentBookActivity.transaction(requires_new: true) { StudentBookActivity.insert_all!([ wrong_owner ]) }
    }.to raise_error(ActiveRecord::InvalidForeignKey)
  end
end
