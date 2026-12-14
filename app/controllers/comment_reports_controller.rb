class CommentReportsController < ApplicationController
  rate_limit to: 10, within: 1.minute, only: :create, by: -> { current_user.id },
    with: -> { redirect_back fallback_location: root_path, alert: "Terlalu banyak laporan. Coba lagi sebentar." }

  def create
    comment = Comment.find(params[:comment_id])
    attributes = params.expect(comment_report: %i[reason note])
    report = comment.reports.new(user: current_user, reason: attributes[:reason], note: attributes[:note])

    if report.save
      redirect_to_discussion(comment, notice: "Laporan terkirim. Terima kasih.")
    else
      redirect_to_discussion(comment, alert: report.errors.full_messages.to_sentence)
    end
  end

  private

  # Back to the discussion section of the comment's product. For a reply, +open+ expands
  # the replies of its parent so the person lands where they were.
  def redirect_to_discussion(comment, **flash_messages)
    redirect_to product_path(comment.product, open: comment.parent_id, anchor: "discussion"), **flash_messages
  end
end
