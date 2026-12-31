class HomeController < ApplicationController
  # allow access without logging in
  allow_unauthenticated_access only: %i[index]
  def index
    @featured_products = Product.includes(:category).with_attached_image.order(created_at: :desc).limit(3)
    # favorites is used to show the most-favorited products, via the counter_cache on the Favorite model.
    # With the counter_cache we can sort products by favorite count without an extra query on the favorites table.
    favorites = Product.includes(:category).with_attached_image.order(favorites_count: :desc, created_at: :desc)
    @top_product = Product.top_of_the_month

    # Favorite Picks: can be filtered with ?category=ID. An unknown ID is treated as "All".
    @categories = Category.order(:name)
    # only look the category up when a filter was chosen: find_by(id: nil) still costs a query
    @selected_category = (@categories.find_by(id: params[:category]) if params[:category].present?)
    # with_attached_image: each card calls product.image.attached?, which was one query per card (N+1).
    # The card does not show the category, so includes(:category) was removed: it only added a query.
    favorites = Product.with_attached_image.order(created_at: :desc)
    favorites = favorites.where(category: @selected_category) if @selected_category
    @favorite_products = favorites.limit(8)
  end
end
