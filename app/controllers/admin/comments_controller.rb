# Product discussion moderation queue: the admin sees all comments and can hide or restore them.
class Admin::CommentsController < Admin::BaseController
  before_action :set_comment, only: %i[hide restore dismiss_reports mute_author]
  def index
    # ?status= is only used when its value is known (visible / hidden)
    @status = params[:status].presence_in(Comment.statuses.keys)
    @comments = Comment.includes(:user, :product).order(created_at: :desc, id: :desc)
    @comments = @comments.where(status: @status) if @status
    @comments = @comments.page(params[:page]).per(20)
  end

  def hide
    Comment.transaction do
      @comment.hidden!
      @comment.resolve_reports!
      @comment.audit!("comment.hidden")
    end
    redirect_back fallback_location: admin_comments_path, notice: "Komentar disembunyikan.", status: :see_other
  end

  def restore
    Comment.transaction do
      @comment.visible!
      @comment.resolve_reports!
      @comment.audit!("comment.restored")
    end
    redirect_back fallback_location: admin_comments_path, notice: "Komentar ditampilkan kembali.", status: :see_other
  end

  def dismiss_reports
    Comment.transaction do
      closed = @comment.resolve_reports!
      @comment.audit!("comment.reports_dismissed", { "reports" => closed })
    end
    redirect_back fallback_location: admin_comment_reports_path, notice: "Laporan diabaikan.", status: :see_other
  end

  def mute_author
    author = @comment.user
    if author.admin?
      redirect_back fallback_location: admin_comment_reports_path, alert: "Admin tidak dapat dibisukan.", status: :see_other
    else
      Comment.transaction do
        author.mute!
        @comment.hidden!
        @comment.resolve_reports!
        author.audit!("user.muted", { "comment_id" => @comment.id })
        @comment.audit!("comment.hidden")
      end
      redirect_back fallback_location: admin_comment_reports_path, notice: "Penulis dibisukan.", status: :see_other
    end
  end



  private
  def set_comment
    @comment = Comment.find(params[:id])
  end
end
