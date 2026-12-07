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
    @selected_category = @categories.find_by(id: params[:category])
    favorites = Product.includes(:category).order(created_at: :desc)
    favorites = favorites.where(category: @selected_category) if @selected_category
    @favorite_products = favorites.limit(8)
  end
end
