module Classrooms
  class CommentsController < ContentController
    def index
      find_jjaek
      authorize @jjaek, :show?
      prepare_comments
      if turbo_frame_request?
        render :index, layout: false
      else
        redirect_to classroom_jjaek_path(@classroom, @jjaek, comments: "1")
      end
    end

    def create
      with_classroom_write do
        find_jjaek(lock: true)
        @comment = @jjaek.comments.build(actor_attributes.merge(content: comment_params[:content]))
        authorize @comment
        @comment.save!
        Notification.schedule_classroom_private_content(@comment)
      end

      respond_with_comments
    rescue ActiveRecord::RecordInvalid
      respond_with_comments(status: :unprocessable_content)
    end

    def update
      result = with_classroom_write do
        find_jjaek(lock: true)
        find_comment
        authorize @comment
        @edit_version = comment_params[:edit_version].to_s
        next :conflict unless @edit_version == @comment.edit_version.to_s

        @comment.update!(content: comment_params[:content])
      end

      if result == :conflict
        redirect_to comments_path(anchor: view_context.dom_id(@comment)), alert: t("content_edit.conflict"), status: :see_other
      else
        respond_with_comments
      end
    rescue ActiveRecord::RecordInvalid
      respond_with_comments(status: :unprocessable_content)
    end

    def destroy
      with_classroom_write do
        find_jjaek(lock: true)
        find_comment
        authorize @comment
        @comment.destroy!
      end

      respond_with_comments
    end

    private

    def find_comment
      @comment = @jjaek.comments.lock.find(params[:id])
      @comment.association(:classroom_jjaek).target = @jjaek
    end

    def respond_with_comments(status: :ok)
      respond_to do |format|
        format.turbo_stream do
          prepare_comments
          render :update, status:
        end
        format.html do
          if status == :ok
            redirect_to comments_path, status: :see_other
          else
            prepare_comments
            prepare_jjaek_summary
            render "classrooms/jjaeks/show", status:
          end
        end
      end
    end

    def comments_path(anchor: nil)
      classroom_jjaek_path(@classroom, @jjaek, comments: "1", anchor:)
    end

    def comment_params
      params.require(:classroom_comment).permit(:content, :edit_version)
    end
  end
end
