require "test_helper"

class ProductTest < ActiveSupport::TestCase
  # test "the truth" do
  #   assert true
  # end

  # ---- best-selling product ignores refunded orders (returns stage 5, Task 3) ----

  test "top_of_the_month does not count sales from refunded orders" do
    buyer    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    popular  = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    ordinary = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    refunded = create_completed_order(user: buyer, product: popular)
    refunded.order_items.first.update_columns(quantity: 5)
    create_refund(refunded)
    create_completed_order(user: buyer, product: ordinary)

    assert_equal ordinary, Product.top_of_the_month
  end

  test "top_of_the_month still picks the product with the most sales when there are no refunds" do
    buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    popular = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    ordinary = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    order = create_completed_order(user: buyer, product: popular)
    order.order_items.first.update_columns(quantity: 5)
    create_completed_order(user: buyer, product: ordinary)

    assert_equal popular, Product.top_of_the_month
  end

  # ---- rating aggregates: read from the cached columns, no query ----

  def rate(product, stars)
    buyer = User.create!(name: "Pembeli", email_address: "rater-#{SecureRandom.hex(4)}@example.com", password: "password")
    create_order(user: buyer, product: product)
    Rating.create!(user: buyer, product: product, stars: stars)
  end

  test "average_rating and ratings_total need no query" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    [ 5, 4, 4 ].each { |stars| rate(product, stars) }
    product = Product.find(product.id)   # fresh object, like a new request

    assert_queries_count(0) do
      assert_equal 3, product.ratings_total
      assert_equal 4.3, product.average_rating
    end
  end

  test "product without ratings has total 0 and average nil, without a query" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)

    assert_queries_count(0) do
      assert_equal 0, product.ratings_total
      assert_nil product.average_rating
    end
  end

  test "average_rating is rounded to one decimal" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    [ 5, 5, 4 ].each { |stars| rate(product, stars) }   # 14 / 3 = 4.666...

    assert_equal 4.7, product.reload.average_rating
  end

  test "reload reads the latest cached numbers" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    rate(product, 5)
    rate(product, 1)

    assert_equal 0, product.ratings_total             # this object was loaded before the ratings
    assert_equal 2, product.reload.ratings_total
    assert_equal 3.0, product.average_rating
  end

  test "refresh_rating_cache repairs numbers that went wrong" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    [ 5, 3 ].each { |stars| rate(product, stars) }
    product.update_columns(ratings_count: 99, ratings_stars_sum: 0)

    Product.refresh_rating_cache(product.id)

    assert_equal [ 2, 8 ], product.reload.values_at(:ratings_count, :ratings_stars_sum)
  end

  test "refresh_rating_cache for a product that no longer exists does not raise" do
    assert_nothing_raised { Product.refresh_rating_cache(0) }
  end

  test "new products start with an empty cache" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)

    assert_equal [ 0, 0 ], product.reload.values_at(:ratings_count, :ratings_stars_sum)
  end

  test "hidden ratings still count toward average and total" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    rate(product, 5)
    rate(product, 1).hidden!

    product = Product.find(product.id)
    assert_equal 2, product.ratings_total
    assert_equal 3.0, product.average_rating
  end

  # ---- stage 4: weighted score, by_rating, min_rating ----
  # The scopes only read the cached columns, so most tests set them directly
  # (much faster than creating dozens of buyers). One test goes through real ratings.

  # a product whose cache says: `count` ratings adding up to `sum` stars
  def product_with(name, count:, sum:)
    Product.create!(name: name, price: 10_000, stock: 5).tap do |product|
      product.update_columns(ratings_count: count, ratings_stars_sum: sum)
    end
  end

  test "rating_score is null without ratings and weighted otherwise" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    assert_nil product.reload.rating_score

    rate(product, 5)   # (5 + 15) / (1 + 5)
    assert_in_delta 3.33, product.reload.rating_score, 0.01

    product.update_columns(ratings_count: 10, ratings_stars_sum: 47)   # (47 + 15) / (10 + 5)
    assert_in_delta 4.13, product.reload.rating_score, 0.01
  end

  test "rating_score has an index" do
    assert ActiveRecord::Base.connection.index_exists?(:products, :rating_score)
  end

  test "by_rating puts many good ratings above one perfect rating" do
    one_perfect = product_with("A", count: 1, sum: 5)     # average 5.0, score 3.33
    many_good   = product_with("B", count: 10, sum: 47)   # average 4.7, score 4.13

    assert_equal [ many_good, one_perfect ], Product.where(id: [ one_perfect, many_good ]).by_rating.to_a
  end

  test "by_rating puts products without ratings last, even below bad ones" do
    unrated = product_with("Baru", count: 0, sum: 0)
    bad     = product_with("Jelek", count: 10, sum: 20)   # average 2.0, score 2.33

    assert_equal [ bad, unrated ], Product.where(id: [ unrated, bad ]).by_rating.to_a
  end

  test "by_rating breaks ties by number of ratings" do
    fewer = product_with("Sedikit", count: 5, sum: 15)   # score 30 / 10 = 3.0
    more  = product_with("Banyak", count: 10, sum: 30)   # score 45 / 15 = 3.0

    assert_equal [ more, fewer ], Product.where(id: [ fewer, more ]).by_rating.to_a
  end

  test "min_rating(4) matches the rounded average that is shown" do
    shown_as_4_0 = product_with("3,95", count: 20, sum: 79)   # 19 x 4 + 1 x 3 = 3.95 -> shown 4,0
    shown_as_3_9 = product_with("3,94", count: 50, sum: 197)  # 47 x 4 + 3 x 3 = 3.94 -> shown 3,9
    exactly_four = product_with("4,0", count: 1, sum: 4)
    perfect      = product_with("5,0", count: 3, sum: 15)
    unrated      = product_with("Baru", count: 0, sum: 0)
    ids = [ shown_as_4_0, shown_as_3_9, exactly_four, perfect, unrated ]

    assert_equal [ shown_as_4_0, exactly_four, perfect ].sort_by(&:id),
                 Product.where(id: ids).min_rating(4).order(:id).to_a
    assert_equal 4.0, shown_as_4_0.reload.average_rating   # same rule as the card
  end

  test "min_rating and by_rating can be chained with other scopes" do
    match = product_with("Sepatu Lari", count: 4, sum: 18)
    product_with("Sepatu Butut", count: 4, sum: 8)
    product_with("Topi Bagus", count: 4, sum: 18)

    assert_equal [ match ], Product.search("Sepatu").min_rating(4).by_rating.to_a
  end
end
