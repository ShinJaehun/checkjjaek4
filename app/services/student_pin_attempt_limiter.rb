require "openssl"

class StudentPinAttemptLimiter
  PER_STUDENT_IP_LIMIT = 5
  PER_STUDENT_LIMIT = 15
  PER_CLASSROOM_IP_LIMIT = 200
  WINDOW = 10.minutes

  def initialize(classroom:, student:, remote_ip:)
    @classroom = classroom
    @student = student
    secret = Rails.application.key_generator.generate_key("student-login-ip", 32)
    @ip_key = OpenSSL::HMAC.hexdigest("SHA256", secret, remote_ip.to_s)
  end

  # All operations run under the classroom lock, including successful logins and PIN resets.
  def blocked?
    attempts.where(scope_key: limits.keys).currently_blocked.exists?
  end

  def record_failure!
    now = Time.current
    attempts.where(expires_at: ..now).delete_all
    limits.each do |key, limit|
      attempt = attempts.find_or_initialize_by(scope_key: key)
      next if attempt.blocked?

      attempt.student = student unless key == classroom_ip_scope
      attempt.expires_at ||= now + WINDOW
      attempt.failure_count += 1
      if attempt.failure_count >= limit
        attempt.blocked = true
        attempt.expires_at = now + WINDOW
      end
      attempt.save!
    end
    blocked?
  end

  def reset!
    attempts.where(student_id: student.id).delete_all if student
  end

  private

  attr_reader :classroom, :student, :ip_key

  def attempts
    classroom.student_login_attempts
  end

  def classroom_ip_scope
    "ip:#{ip_key}"
  end

  def limits
    result = { classroom_ip_scope => PER_CLASSROOM_IP_LIMIT }
    if student
      result["student:#{student.id}"] = PER_STUDENT_LIMIT
      result["student:#{student.id}:ip:#{ip_key}"] = PER_STUDENT_IP_LIMIT
    end
    result
  end
end
