module ClassroomFeedHelper
  def classroom_content_with_hashtags(jjaek)
    source = jjaek.content
    parts = []
    offset = 0
    source.scan(Tag::HASHTAG_PATTERN) do
      match = Regexp.last_match
      parts << source[offset...match.begin(0)]
      name = Tag.canonical_name(match[1])
      parts << if name
        link_to(match[0], classroom_path(jjaek.classroom, tag: name),
                class: "font-semibold text-amber-700 underline underline-offset-2")
      else
        match[0]
      end
      offset = match.end(0)
    end
    parts << source[offset..]
    safe_join(parts)
  end
end
