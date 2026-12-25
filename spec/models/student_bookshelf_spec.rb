require "rails_helper"

RSpec.describe StudentBookshelf, type: :model do
  let(:teacher) { User.create!(name: "Teacher", email: "student-bookshelf-teacher@example.com", password: "password123!", teacher: true) }
  let(:classroom) { Classroom.create!(teacher:, name: "Reading", application_purpose: "Read together") }
  let(:student) { classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first) }

  it "starts with a fixed first bookshelf and appends regular shelves in order" do
    default_shelf = student.default_bookshelf
    first = student.student_bookshelves.create!(name: "Novels", color_key: "blue")
    second = student.student_bookshelves.create!(name: "Comics", color_key: "pink")

    expect(default_shelf).to have_attributes(name: "내 책장", is_default: true, position: 0, color_key: "stone")
    expect(student.student_bookshelves.default_first).to eq([ default_shelf, first, second ])
    expect([ first.position, second.position ]).to eq([ 1, 2 ])
    expect(first.update(name: "Stories", color_key: "purple")).to be(true)
    expect(described_class.column_names).not_to include("visibility")
  end

  it "keeps the default bookshelf immutable and permits removing only empty regular shelves" do
    default_shelf = student.default_bookshelf
    [ { name: "Renamed" }, { color_key: "blue" }, { position: 1 }, { is_default: false } ].each do |change|
      expect(default_shelf.reload.update(change)).to be(false)
    end
    expect(default_shelf.destroy).to be(false)
    expect(student.default_bookshelf).to eq(default_shelf)

    shelf = student.student_bookshelves.create!(name: "Novels")
    book = Book.create!(title: "Novel")
    entry = student.student_bookshelf_entries.create!(book:, student_bookshelf: shelf)
    expect(shelf.destroy).to be(false)
    expect {
      described_class.transaction(requires_new: true) { described_class.where(id: shelf.id).delete_all }
    }.to raise_error(ActiveRecord::InvalidForeignKey)
    entry.destroy!
    expect(shelf.reload.destroy).to be_destroyed
  end

  it "includes the default shelf in the limit and rejects duplicate names and unknown colors" do
    student.student_bookshelves.create!(name: "Novels")
    expect(student.student_bookshelves.build(name: "Novels")).to be_invalid
    expect(student.student_bookshelves.build(name: "Unknown color", color_key: "teal")).to be_invalid

    18.times { |index| student.student_bookshelves.create!(name: "Shelf #{index}") }
    extra = student.student_bookshelves.build(name: "Over the limit")
    expect(extra.save).to be(false)
    expect(extra.errors.added?(:base, :too_many_bookshelves, count: 20)).to be(true)
    expect(student.student_bookshelves.count).to eq(20)
  end

  it "enforces the unique default, bookshelf names, and allowed attributes in PostgreSQL" do
    row = { student_id: student.id, name: "내 책장", is_default: true, position: 0 }
    expect {
      described_class.transaction(requires_new: true) { described_class.insert_all!([ row ]) }
    }.to raise_error(ActiveRecord::RecordNotUnique)

    shelf = student.student_bookshelves.create!(name: "Novels")
    expect {
      described_class.transaction(requires_new: true) do
        described_class.insert_all!([ { student_id: student.id, name: shelf.name, position: 2 } ])
      end
    }.to raise_error(ActiveRecord::RecordNotUnique)

    [ { name: "Regular", position: 0 }, { name: "Regular", position: 1, color_key: "unknown" },
      row.merge(position: 1) ].each do |attributes|
      expect {
        described_class.transaction(requires_new: true) do
          described_class.insert_all!([ attributes.merge(student_id: student.id) ])
        end
      }.to raise_error(ActiveRecord::StatementInvalid, /student_bookshelves_(default_and_position|valid_color)/)
    end
  end
end
