class StudentPolicy < ApplicationPolicy
  def show?
    user.is_a?(Student) && user == record && record.active? && record.classroom.student_login_available?
  end

  alias_method :change_pin?, :show?
end
