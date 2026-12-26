module Classrooms
  class Apply
    def initialize(classroom, actor:)
      @classroom = classroom
      @actor = actor
    end

    def call!
      actor.with_lock("FOR NO KEY UPDATE") do
        raise Pundit::NotAuthorizedError unless classroom.new_record? && classroom.pending_approval? &&
          ClassroomPolicy.new(actor, classroom).create?

        classroom.teacher = actor
        classroom.save!
        classroom.record_event!(event_type: :opening_requested, actor:, detail: classroom.description.presence)
      end
      classroom
    end

    private

    attr_reader :classroom, :actor
  end
end
