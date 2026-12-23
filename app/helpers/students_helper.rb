module StudentsHelper
  def student_avatar_image(student, **options)
    image_tag "avatars/#{student.avatar_key}_128.png", **options
  end
end
