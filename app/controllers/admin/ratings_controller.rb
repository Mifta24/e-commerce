# Review moderation queue: the admin sees every review with text or photos and can hide or restore it.
# Hiding only hides the content (text and photos); the stars still count toward the product average.
class Admin::RatingsController < Admin::BaseController
  def index
    # ?status= is only used when its value is known (visible / hidden)
    @status = params[:status].presence_in(Rating.statuses.keys)
    # with_review: stars-only ratings have nothing to moderate, so they are left out
    @ratings = Rating.with_review.includes(:user, :product).with_attached_photos
                     .order(created_at: :desc, id: :desc)
    @ratings = @ratings.where(status: @status) if @status
    @ratings = @ratings.page(params[:page]).per(20)
  end

  def hide
    Rating.transaction do
      rating = Rating.find(params[:id])
      rating.hidden!
      rating.audit!("rating.hidden")
    end
    redirect_back fallback_location: admin_ratings_path, notice: "Ulasan disembunyikan.", status: :see_other
  end

  def restore
    Rating.transaction do
      rating = Rating.find(params[:id])
      rating.visible!
      rating.audit!("rating.restored")
    end
    redirect_back fallback_location: admin_ratings_path, notice: "Ulasan ditampilkan kembali.", status: :see_other
  end
end
