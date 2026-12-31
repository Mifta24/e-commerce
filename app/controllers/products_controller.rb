# Store catalog for buyers: read-only. Product management lives in Admin::ProductsController.
class ProductsController < ApplicationController
  allow_unauthenticated_access # the catalog is open to the public

  def index
    # only known values are used; anything else falls back to the default
    @sort = params[:sort].presence_in(%w[rating])
    @min_rating = 4 if params[:min_rating] == "4"
    @categories = Category.order(:name)
    # only look the category up when a filter was chosen: find_by(id: nil) still costs a query
    @selected_category = (@categories.find_by(id: params[:category]) if params[:category].present?)
    # Optional filter via ?category=ID. An unknown ID is treated as "All".
    @products = Product.search(params[:q]).for_card.with_attached_image.order(created_at: :desc, id: :desc)
    @products = @products.where(category: @selected_category) if @selected_category
    @products = @products.reorder(nil).by_rating if @sort
    @products = @products.min_rating(@min_rating) if @min_rating
    @products = @products.page(params[:page]).per(12)
  end

  def show
    @product = Product.find(params.expect(:id))
    # top-level comments only; replies are preloaded via includes (avoids N+1)
    @comments = @product.comments.top_level.includes(:user, replies: :user).order(created_at: :desc, id: :desc)
    .page(params[:reply_page]).per(5)
    # ids of the comments this user has already reported (a guest has none); one query for the whole page
    @reported_comment_ids = current_user ? current_user.comment_reports.where(comment: @product.comments).pluck(:comment_id) : []
    # the discussion count only includes visible comments (top-level + replies)
    @discussions_count = @product.comments.visible.count
    # @can_rate tells the view whether the current user may rate this product (only buyers who have purchased it).
    # The safe navigation operator handles a guest (current_user is nil).
    @can_rate = current_user&.purchased?(@product) || false
    @my_rating = current_user&.ratings&.find_by(product: @product)
    reviews = @product.ratings.with_review.includes(:user).visible.with_attached_photos
    reviews = reviews.where.not(user_id: current_user.id) if current_user
    @reviews = reviews.order(created_at: :desc, id: :desc).page(params[:reviews_page]).per(5)
  end
end
