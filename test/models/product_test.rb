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
end
