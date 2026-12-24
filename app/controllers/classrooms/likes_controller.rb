module Classrooms
  class LikesController < ContentController
    def create
      with_classroom_write do
        find_jjaek(lock: true)
        like = @jjaek.likes.find_or_initialize_by(actor_ids)
        like.association(:classroom_jjaek).target = @jjaek
        authorize like
        like.save! if like.new_record?
      end

      respond_with_like
    end

    def destroy
      with_classroom_write do
        find_jjaek(lock: true)
        like = @jjaek.likes.find_or_initialize_by(actor_ids)
        like.association(:classroom_jjaek).target = @jjaek
        authorize like
        like.destroy! if like.persisted?
      end

      respond_with_like
    end

    private

    def respond_with_like
      respond_to do |format|
        format.turbo_stream do
          prepare_jjaek_summary
          render :update
        end
        format.html { redirect_to classroom_jjaek_path(@classroom, @jjaek), status: :see_other }
      end
    end
  end
end
