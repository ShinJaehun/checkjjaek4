class HomePolicy < ApplicationPolicy
  def show?
    user.present? && !user.global_admin?
  end
end
