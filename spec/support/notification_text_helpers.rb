module NotificationTextHelpers
  def notification_text(node)
    node.text.squish
  end
end

RSpec.configure do |config|
  config.include NotificationTextHelpers, type: :request
end
