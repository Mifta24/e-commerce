require "test_helper"

class RatingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    create_order(user: @user, product: @product)   # completed
  end

  def post_rating(stars: 4, body: nil)
    post product_rating_url(@product), params: { rating: { stars: stars, body: body } }
  end

  def patch_rating(stars: 2, body: nil)
    patch product_rating_url(@product), params: { rating: { stars: stars, body: body } }
  end

  # ---- login ----

  test "guest is redirected to login and creates no rating" do
    assert_no_difference "Rating.count" do
      post_rating
    end
    assert_redirected_to new_session_url
  end

  test "guest cannot update a rating" do
    rating = Rating.create!(user: @user, product: @product, stars: 5)

    patch_rating(stars: 1)

    assert_redirected_to new_session_url
    assert_equal 5, rating.reload.stars
  end

  # ---- create ----

  test "buyer with a completed order creates a rating" do
    sign_in_as @user

    assert_difference "Rating.count", 1 do
      post_rating(stars: 4, body: "Nyaman dipakai")
    end
    assert_redirected_to product_url(@product, anchor: "rating")
    assert_equal "Rating berhasil dikirim.", flash[:notice]

    rating = Rating.last
    assert_equal [ @user, @product, 4, "Nyaman dipakai" ], [ rating.user, rating.product, rating.stars, rating.body ]
  end

  test "server refuses a hand-made request from a user who has not bought the product" do
    stranger = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    create_order(user: stranger, product: @product, status: :shipped)   # not received yet
    sign_in_as stranger

    assert_no_difference "Rating.count" do
      post_rating
    end
    assert_redirected_to product_url(@product, anchor: "rating")
    assert_not_nil flash[:alert]
  end

  test "invalid stars are rejected with a message" do
    sign_in_as @user

    [ "0", "6", "4.5" ].each do |stars|
      assert_no_difference "Rating.count" do
        post_rating(stars: stars)
      end
      assert_not_nil flash[:alert], "#{stars} should show an alert"
    end
  end

  test "missing rating params is a bad request" do
    sign_in_as @user

    assert_no_difference "Rating.count" do
      post product_rating_url(@product), params: {}
    end
    assert_response :bad_request
  end

  test "posting twice does not create a second rating" do
    sign_in_as @user
    post_rating(stars: 4)

    assert_no_difference "Rating.count" do
      post_rating(stars: 1)
    end
    assert_not_nil flash[:alert]
    assert_equal 4, Rating.last.stars
  end

  test "product id cannot be swapped through the form params" do
    other_product = Product.create!(name: "Kemeja", price: 50_000, stock: 3)
    create_order(user: @user, product: other_product)
    sign_in_as @user

    post product_rating_url(@product), params: { rating: { stars: 4, product_id: other_product.id } }

    assert_equal @product, Rating.last.product
  end

  # ---- update ----

  test "buyer updates their own rating" do
    rating = Rating.create!(user: @user, product: @product, stars: 5)
    sign_in_as @user

    patch_rating(stars: 2, body: "Cepat rusak")

    assert_redirected_to product_url(@product, anchor: "rating")
    assert_equal "Rating berhasil diperbarui.", flash[:notice]
    assert_equal [ 2, "Cepat rusak" ], [ rating.reload.stars, rating.body ]
  end

  test "update without an existing rating shows a message" do
    sign_in_as @user

    patch_rating

    assert_redirected_to product_url(@product, anchor: "rating")
    assert_equal "Rating tidak ditemukan.", flash[:alert]
  end

  test "a user cannot change another user's rating" do
    rating = Rating.create!(user: @user, product: @product, stars: 5)
    other_buyer = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    create_order(user: other_buyer, product: @product)
    sign_in_as other_buyer

    patch_rating(stars: 1)

    assert_equal "Rating tidak ditemukan.", flash[:alert]
    assert_equal 5, rating.reload.stars
  end

  test "invalid update keeps the old values" do
    rating = Rating.create!(user: @user, product: @product, stars: 5, body: "Bagus")
    sign_in_as @user

    patch_rating(stars: 9, body: "Jelek")

    assert_not_nil flash[:alert]
    assert_equal [ 5, "Bagus" ], [ rating.reload.stars, rating.body ]
  end

  test "unknown product returns not found" do
    sign_in_as @user

    post product_rating_url(product_id: 0), params: { rating: { stars: 4 } }

    assert_response :not_found
  end

  # ---- double click: two requests pass validation, the unique index rejects the second ----

  # Makes Rating#save behave as if another request inserted the same rating a moment earlier.
  def simulate_duplicate_insert
    original = Rating.instance_method(:save)
    Rating.define_method(:save) { |*| raise ActiveRecord::RecordNotUnique, "duplicate key value violates unique constraint" }
    yield
  ensure
    Rating.define_method(:save, original)
  end

  test "a duplicate caught by the database shows a message instead of an error page" do
    sign_in_as @user

    simulate_duplicate_insert { post_rating }

    assert_redirected_to product_url(@product, anchor: "rating")
    assert_equal "Anda sudah memberi rating untuk produk ini.", flash[:alert]
  end
end
