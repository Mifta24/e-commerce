class RatingsController < ApplicationController
  # write limit within one minute: 10 ratings per user
  rate_limit to: 10, within: 1.minute, only: %i[create update], by: -> { current_user.id },
  # if the limit is exceeded, redirect to the product page with the "rating" anchor and show an alert.
  # The anchor marks the rating section of the product page so the user lands directly on it.
  with: -> { redirect_to product_path(params[:product_id], anchor: "rating"), alert: "Terlalu banyak rating. Coba lagi sebentar." }

  before_action :set_product

  def create
    rating = current_user.ratings.new(product: @product)
    if assign_image_attributes(rating, rating_attributes, :photos, max_files: Rating::MAX_PHOTOS) && rating.save
      redirect_to_rating(notice: "Rating berhasil dikirim.")
    else
      redirect_to_rating(alert: rating.errors.full_messages.to_sentence)
    end
  rescue ActiveRecord::RecordNotUnique
    # This rescue handles the case where a user tries to create a second rating for the same product. The database enforces uniqueness, so if a duplicate is attempted, it raises an error. We catch that and redirect with an alert.
    redirect_to_rating(alert: "Anda sudah memberi rating untuk produk ini.")
  end

  def update
    rating = current_user.ratings.find_by(product: @product)
    return redirect_to_rating(alert: "Rating tidak ditemukan.") if rating.nil?

    # && skips save when an uploaded photo fails validation.
    if assign_image_attributes(rating, rating_attributes, :photos, max_files: Rating::MAX_PHOTOS) && rating.save
      redirect_to_rating(notice: "Rating berhasil diperbarui.")
    else
      redirect_to_rating(alert: rating.errors.full_messages.to_sentence)
    end
  end

  private
  def set_product
    @product = Product.find(params[:product_id])
  end

  # raw values: do not call to_i here, otherwise "4.5" would slip through as 4
  def rating_attributes
    attributes = require_file_uploads(params.expect(rating: [ :stars, :body, photos: [] ]), :photos)

    # Keep existing photos when the file input is empty.
    Array(attributes[:photos]).compact_blank.empty? ? attributes.except(:photos) : attributes
  end

  def redirect_to_rating(**flash_messages)
    # redirects back to the product page with the "rating" anchor, passing along extra
    # flash messages (notice or alert) as keyword arguments to redirect_to.
    redirect_to product_path(@product, anchor: "rating"), **flash_messages
  end
end
