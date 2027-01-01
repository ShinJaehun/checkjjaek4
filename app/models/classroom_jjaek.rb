class ClassroomJjaek < ApplicationRecord
  include ClassroomContentActor

  MAX_ATTACHED_BOOKS = 5
  MODERATION_HIDE_REASONS = %w[inappropriate_content personal_information service_disruption other].freeze

  belongs_to :classroom
  belongs_to :target_user, class_name: "User", optional: true
  belongs_to :target_student, class_name: "Student", optional: true
  attr_readonly :classroom_id, :target_user_id, :target_student_id, :teacher_assignment_version

  has_many :comments, class_name: "ClassroomComment", dependent: :delete_all, inverse_of: :classroom_jjaek
  has_many :likes, class_name: "ClassroomLike", dependent: :delete_all, inverse_of: :classroom_jjaek
  has_many :moderation_actions, as: :target
  has_many :classroom_jjaek_books, -> { order(:position) }, dependent: :delete_all, inverse_of: :classroom_jjaek
  has_many :attached_books, through: :classroom_jjaek_books, source: :book
  has_many :classroom_jjaek_tags, dependent: :delete_all, inverse_of: :classroom_jjaek

  normalizes :content, with: ->(content) { content.gsub(/\r\n?/, "\n") }
  validates :content, presence: true, length: { maximum: 200 }, unless: :deleted?
  validates :content, absence: true, if: :deleted?
  validate :valid_target, on: :create

  before_create :record_teacher_assignment_version
  before_update :record_content_edit, if: :will_save_change_to_content?
  after_save :refresh_tags!, if: :saved_change_to_content?

  scope :tagged, ->(name) {
    where(id: ClassroomJjaekTag.where(name:).select(:classroom_jjaek_id))
  }

  scope :public_posts, -> { where(target_user_id: nil, target_student_id: nil) }

  def private_post?
    target_user_id.present? || target_student_id.present?
  end

  def recipient
    target_student || target_user
  end

  def conversation_student
    target_student || student
  end

  def conversation_teacher_id
    target_user_id || user_id
  end

  def deleted?
    deleted_at.present?
  end

  def hidden?
    hidden_at.present?
  end

  # Called under the classroom lock on writes. A new book is persisted only
  # as part of the same transaction as the post and its attachment rows.
  def save_with_books!(books)
    identities = books.map { |book| book.id || book.canonical_isbn || book.external_url }
    if books.size > MAX_ATTACHED_BOOKS || identities.uniq.size != books.size
      errors.add(:attached_books, :invalid)
      raise ActiveRecord::RecordInvalid, self
    end

    transaction(requires_new: true) do
      books_changed = new_record? || books.map(&:id) != attached_books.pluck(:id)
      self.edit_version += 1 if persisted? && books_changed
      save!
      if books_changed
        classroom_jjaek_books.delete_all
        books.each_with_index do |book, position|
          book.save! if book.new_record?
          classroom_jjaek_books.create!(book:, position:)
        end
        association(:attached_books).reset
      end
    end
  end

  def remove!
    transaction(requires_new: true) do
      if comments.exists?
        update!(content: nil, deleted_at: Time.current)
        classroom_jjaek_books.delete_all
        association(:attached_books).reset
      else
        destroy!
      end
    end
  end

  private

  def record_teacher_assignment_version
    self.teacher_assignment_version = private_post? ? classroom.teacher_assignment_version : nil
  end

  def valid_target
    targets_user = target_user_id.present? || target_user.present?
    targets_student = target_student_id.present? || target_student.present?
    return unless targets_user || targets_student

    if !classroom&.active? || classroom.operation_suspended? || (targets_user && targets_student)
      errors.add(:base, :invalid)
    elsif targets_user
      unless (student_id.present? || student.present?) && target_user&.id == classroom.teacher_id &&
          target_user&.teacher? && target_user.moderation_status == :active
        errors.add(:target_user, :invalid)
      end
    elsif !(user_id.present? || user.present?) || !target_student&.active? || target_student.classroom_id != classroom.id
      errors.add(:target_student, :invalid)
    end
  end

  def record_content_edit
    self.edit_version = edit_version_in_database + 1
    self.content_edited_at = Time.current unless deleted?
  end

  def refresh_tags!
    names = Tag.extract_names(content)
    classroom_jjaek_tags.where.not(name: names).delete_all
    names.each { |name| classroom_jjaek_tags.find_or_create_by!(name:) }
  end
end
