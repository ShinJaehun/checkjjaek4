module StudentLoginTokenPathFilter
  STUDENT_LOGIN_PATH_PATTERN = %r{\A/c/[^/?]+(?=/|\?|$)}.freeze

  def filtered_path
    super.sub(STUDENT_LOGIN_PATH_PATTERN, "/c/[FILTERED]")
  end
end

ActionDispatch::Request.prepend(StudentLoginTokenPathFilter)
Rails.application.config.filter_redirect += [ %r{/c/[^/?]+(?:/|\?|$)} ]
