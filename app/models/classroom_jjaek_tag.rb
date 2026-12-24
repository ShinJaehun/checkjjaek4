class ClassroomJjaekTag < ApplicationRecord
  belongs_to :classroom_jjaek, inverse_of: :classroom_jjaek_tags

  normalizes :name, with: ->(name) { Tag.canonical_name(name) }
  validates :name, presence: true, format: { with: Tag::NAME_PATTERN }
end
