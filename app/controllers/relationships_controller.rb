class RelationshipsController < ApplicationController
  include RelationshipManagement

  def index
    authorize current_user, :manage_relationships?
    relationship_page
    render :index, formats: [ :html ]
  end
end
