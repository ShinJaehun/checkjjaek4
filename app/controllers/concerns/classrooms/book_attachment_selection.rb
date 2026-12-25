module Classrooms
  module BookAttachmentSelection
    extend ActiveSupport::Concern
    include BookSelection

    private

    def book_selection_actor
      pundit_user
    end

    def external_book_selection_token(key)
      key.delete_prefix("result:") if key.start_with?("result:") && key.bytesize <= 16.kilobytes
    end
  end
end
