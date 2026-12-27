# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  "book_note.title", "book_note.body", /\Aq\z/, /\Acontent_q\z/, /\Areturn_to\z/,
  "jjaek.content", "comment.content", "moderation_action.internal_note", "moderation_action.public_reason",
  "teacher_qualification_change.reason", "classroom.name", "classroom.description",
  "classroom_operation.reason",
  "student.name", "bulk_student_registration.names", /\Astudents\z/, :student_pin
]
