require "rails_helper"

RSpec.describe Announcement, type: :model do
  it "advances the edit version only for stored changes to the title or body" do
    author = User.create!(name: "Operator", email: "announcement-version@example.com", password: "password123!")
    announcement = described_class.create!(author:, title: "Title", body: "Body")

    expect { announcement.update!(title: "Title") }.not_to change(announcement, :edit_version)
    expect { announcement.update!(title: "New title") }.to change(announcement, :edit_version).by(1)
    expect { announcement.update!(body: "New body") }.to change(announcement, :edit_version).by(1)
    expect { announcement.publish! }.not_to change(announcement, :edit_version)
    expect { announcement.withdraw! }.not_to change(announcement, :edit_version)
  end
end
