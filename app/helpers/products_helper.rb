module ProductsHelper
  # Link params for the product list that keep the active search, category, sort and 4-star filter.
  # Pass a key with nil to drop it, e.g. product_list_params(sort: nil).
  def product_list_params(**changes)
    { q: params[:q], category: @selected_category&.id, sort: @sort, min_rating: @min_rating }
      .merge(changes).compact_blank
  end
end
