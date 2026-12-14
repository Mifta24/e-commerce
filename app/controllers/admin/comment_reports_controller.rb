# Report queue: comments that readers reported and no admin has handled yet, most reported first.
class Admin::CommentReportsController < Admin::BaseController
  def index
    # preload (not includes): includes + group would turn into one JOIN and break the counts
    @comments = Comment.with_pending_report_count
                       .preload(:user, :product, :reports)
                       .page(params[:page]).per(20)
  end
end
