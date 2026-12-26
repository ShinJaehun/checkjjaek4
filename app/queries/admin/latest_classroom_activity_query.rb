module Admin
  class LatestClassroomActivityQuery
    Activity = Struct.new(:kind, :created_at, keyword_init: true)

    def initialize(classroom_ids:)
      @classroom_ids = classroom_ids
    end

    def call
      public_posts = ClassroomJjaek.public_posts.where(classroom_id: @classroom_ids)
      post_times = public_posts.group(:classroom_id).maximum(:created_at)
      comment_times = ClassroomComment.joins(:classroom_jjaek).merge(public_posts)
        .group("classroom_jjaeks.classroom_id").maximum(:created_at)

      (post_times.keys | comment_times.keys).index_with do |classroom_id|
        post_time = post_times[classroom_id]
        comment_time = comment_times[classroom_id]
        if comment_time && (!post_time || comment_time > post_time)
          Activity.new(kind: :comments, created_at: comment_time)
        else
          Activity.new(kind: :classroom_general, created_at: post_time)
        end
      end
    end
  end
end
