# Devise sign-in, registration and remember-me authentication all replace the Student context.
Warden::Manager.after_set_user(scope: :user) do |_user, warden, _options|
  warden.raw_session&.delete("student_authentication")
end
