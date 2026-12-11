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

  # ---- rating aggregates: one query for both numbers ----

  def rate(product, stars)
    buyer = User.create!(name: "Pembeli", email_address: "rater-#{SecureRandom.hex(4)}@example.com", password: "password")
    create_order(user: buyer, product: product)
    Rating.create!(user: buyer, product: product, stars: stars)
  end

  test "average_rating and ratings_total come from one query, however often they are read" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    [ 5, 4, 4 ].each { |stars| rate(product, stars) }
    product = Product.find(product.id)   # fresh object, like a new request

    assert_queries_count(1) do
      assert_equal 3, product.ratings_total
      assert_equal 4.3, product.average_rating
      product.ratings_total
      product.average_rating
    end
  end

  test "product without ratings has total 0 and average nil, also in one query" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)

    assert_queries_count(1) do
      assert_equal 0, product.ratings_total
      assert_nil product.average_rating
    end
  end

  test "reload forgets the remembered numbers" do
    product = Product.create!(name: "Topi", price: 30_000, stock: 5)
    rate(product, 5)
    assert_equal 1, product.ratings_total

    rate(product, 1)

    assert_equal 1, product.ratings_total            # remembered for this object
    assert_equal 2, product.reload.ratings_total     # reload reads again
    assert_equal 3.0, product.average_rating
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
