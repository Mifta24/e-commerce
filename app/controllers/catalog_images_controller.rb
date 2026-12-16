class CatalogImagesController < ApplicationController
  allow_unauthenticated_access

  def product_image
    product = Product.find(params[:product_id])
    attachment = product.image_attachment
    raise ActiveRecord::RecordNotFound unless attachment && attachment.id.to_s == params[:id]

    expires_in 1.hour
    serve_variant(attachment)
  end

  def rating_photo
    rating = Rating.where(product_id: params[:product_id]).find(params[:rating_id])
    raise ActiveRecord::RecordNotFound unless rating.visible? || current_user&.id == rating.user_id

    no_store
    serve_variant(rating.photos.find(params[:id]))
  end

  private

  def serve_variant(attachment)
    size = params[:size]
    raise ActiveRecord::RecordNotFound unless %w[thumb medium].include?(size)
    # A legacy blob can be attached to more than one record.
    raise ActiveRecord::RecordNotFound if attachment.blob.attachments.exists?(record_type: %w[Message Payment ReturnRequest])

    variant = attachment.variant(size.to_sym).processed
    send_data variant.download, type: variant.variation.content_type,
              disposition: "inline", filename: variant.filename.to_s
  end
end
