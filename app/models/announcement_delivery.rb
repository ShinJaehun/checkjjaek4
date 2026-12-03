class AnnouncementDelivery < ApplicationRecord
  belongs_to :announcement
  belongs_to :recipient, class_name: "User"

  def self.snapshot!(announcement, recipients)
    with_connection do |connection|
      announcement_id = connection.quote(announcement.id)
      recipient_ids = recipients.select(:id).to_sql
      connection.execute(<<~SQL)
        INSERT INTO announcement_deliveries (announcement_id, recipient_id)
        SELECT #{announcement_id}, recipients.id FROM (#{recipient_ids}) AS recipients
      SQL
    end
  end
end
