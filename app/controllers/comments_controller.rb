class CommentsController < ApplicationController
  before_action :reject_if_muted, only: :create
  # write limit: 10 comments per minute per user (same pattern as SessionsController)
  rate_limit to: 10, within: 1.minute, only: :create, by: -> { current_user.id },
    with: -> { redirect_to product_path(params[:product_id], anchor: "discussion"), alert: "Terlalu banyak komentar. Coba lagi sebentar." }

  def create
    product = Product.find(params[:product_id])
    # build a new comment from the attributes accepted from the form
    attributes = params.expect(comment: %i[body parent_id])

    parent = nil

    if attributes[:parent_id].present?
      parent = product.comments.find_by(id: attributes[:parent_id])
      # if the parent is not found, set an error message and redirect to the product page
      return redirect_to_discussion(product, alert: "Komentar yang dibalas tidak ditemukan.") if parent.nil?
      parent = parent.parent || parent # if the parent has its own parent, use that one (the top-level comment)
    end

    comment = product.comments.new(body: attributes[:body], user: current_user, parent: parent)
    if comment.save
      # if the comment was saved, redirect to the product discussion with a success message
      redirect_to_discussion(product, open: parent&.id, notice: "Komentar berhasil dikirim.")
    else
      redirect_to_discussion(product, alert: comment.errors.full_messages.to_sentence)
    end
  end

  private

  # Redirects to the discussion section of the given product, passing along extra flash
  # messages (notice or alert) as keyword arguments. +open+ is the id of the comment whose
  # replies should be expanded.
  def redirect_to_discussion(product, open: nil, **flash_messages)
    redirect_to product_path(product, open: open, anchor: "discussion"), **flash_messages
  end

  def reject_if_muted
    if current_user.muted?
      redirect_to product_path(params[:product_id], anchor: "discussion"), alert: "Akun Anda dibatasi dan tidak dapat berkomentar."
    end
  end
end
