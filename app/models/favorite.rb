class Favorite < ApplicationRecord
  belongs_to :user
  belongs_to :product, counter_cache: true
  # counter_cache is a Rails feature for counting associated records. With counter_cache: true on
  # the belongs_to association, Rails automatically updates the favorites_count column on products
  # whenever a related Favorite changes. This lets us quickly know how many users favorited a
  # product without running an extra query on the favorites table.

  validates :user_id, uniqueness: { scope: :product_id, message: "Sudah memfavoritkan produk ini" }

end
