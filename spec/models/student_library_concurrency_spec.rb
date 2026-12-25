require "rails_helper"

RSpec.describe "Concurrent student library writes" do
  self.use_transactional_tests = false

  before do
    @teacher = User.create!(name: "Teacher", email: "student-library-#{SecureRandom.hex(6)}@example.com",
                            password: "password123!", teacher: true)
    @classroom = Classroom.create!(teacher: @teacher, name: "Reading", application_purpose: "Read together")
    @student = @classroom.students.create!(name: "Reader", student_number: 1, avatar_key: Student::AVATAR_KEYS.first)
  end

  after do
    StudentBookActivity.where(student_id: @student.id).delete_all
    StudentBookshelfEntry.where(student_id: @student.id).delete_all
    @student.delete
    @book&.destroy!
    @classroom.destroy!
    @teacher.destroy!
  end

  def concurrently
    student_id = @student.id
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do |index|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          student = Student.find(student_id)
          ready << true
          start.pop
          yield student, index
          :saved
        rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, StudentBookshelfEntry::PlacementConflict
          :rejected
        end
      end
    end
    threads.size.times { ready.pop }
    threads.size.times { start << true }
    threads.map(&:value)
  end

  it "serializes two attempts to fill the last bookshelf place" do
    8.times { |index| @student.student_bookshelves.create!(name: "Shelf #{index}") }

    results = concurrently { |student, index| student.student_bookshelves.create!(name: "Candidate #{index}") }

    expect(results).to contain_exactly(:saved, :rejected)
    expect(@student.student_bookshelves.count).to eq(10)
    expect(@student.student_bookshelves.where(is_default: true).count).to eq(1)
  end

  it "retains a single reading record, placement and activity for simultaneous additions" do
    @book = Book.create!(title: "Shared novel")
    book_id = @book.id

    results = concurrently { |student, _index| student.student_bookshelf_entries.create!(book_id:) }

    expect(results).to contain_exactly(:saved, :rejected)
    expect(@student.student_books.where(book_id:).count).to eq(1)
    expect(@student.student_bookshelf_entries.where(book_id:).count).to eq(1)
    expect(@student.student_book_activities.where(book_id:).count).to eq(1)
  end

  it "rejects one of two moves from the same placement snapshot" do
    @book = Book.create!(title: "Shared novel")
    entry = @student.student_bookshelf_entries.create!(book: @book)
    source_id = entry.student_bookshelf_id
    target_ids = %w[Comics Novels].map { |name| @student.student_bookshelves.create!(name:).id }

    results = concurrently do |student, index|
      student.student_bookshelf_entries.find(entry.id).move_to_bookshelf!(
        student.student_bookshelves.find(target_ids.fetch(index)), expected_bookshelf_id: source_id
      )
    end

    expect(results).to contain_exactly(:saved, :rejected)
    expect(target_ids).to include(entry.reload.student_bookshelf_id)
    expect(@student.student_bookshelf_entries.where(book: @book).count).to eq(1)
    expect(@student.student_book_activities.where(book: @book).count).to eq(1)
  end
end
