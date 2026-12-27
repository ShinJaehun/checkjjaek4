class HomesController < ApplicationController
  include HomeFeedContext

  before_action :prepare_feed_response_format, only: :show

  def show
    return redirect_to(admin_root_path) if policy(User).view_admin_inventory?

    authorize :home, :show?
    prepare_home_feed
    return render_feed_page(context: :home, next_url: @feed_next_url) if feed_page_request?

    @jjaek = Jjaek.new(user: current_user)
  end
end
