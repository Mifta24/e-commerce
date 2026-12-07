# Product discussion moderation queue: the admin sees all comments and can hide or restore them.
class Admin::CommentsController < Admin::BaseController
  def index
    # ?status= is only used when its value is known (visible / hidden)
    @status = params[:status].presence_in(Comment.statuses.keys)
    @comments = Comment.includes(:user, :product).order(created_at: :desc, id: :desc)
    @comments = @comments.where(status: @status) if @status
    @comments = @comments.page(params[:page]).per(20)
  end

  def hide
    Comment.find(params[:id]).hidden!
    redirect_back fallback_location: admin_comments_path, notice: "Komentar disembunyikan.", status: :see_other
  end

  def restore
    Comment.find(params[:id]).visible!
    redirect_back fallback_location: admin_comments_path, notice: "Komentar ditampilkan kembali.", status: :see_other
  end
end
