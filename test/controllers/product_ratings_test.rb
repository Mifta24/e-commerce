require "test_helper"

# The rating section on the product page: summary, written reviews, and who sees the form.
class ProductRatingsTest < ActionDispatch::IntegrationTest
  setup do
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    create_order(user: @buyer, product: @product)   # completed
  end

  # a completed buyer of @product with their own rating
  def rated_by(name, stars:, body: nil, created_at: Time.current)
    user = User.create!(name: name, email_address: "#{name.downcase}-#{SecureRandom.hex(3)}@example.com", password: "password")
    create_order(user: user, product: @product)
    Rating.create!(user: user, product: @product, stars: stars, body: body, created_at: created_at)
  end

  # ---- summary ----

  test "product without ratings says so" do
    get product_url(@product)

    assert_select "#rating", text: /Belum ada rating/
  end

  test "summary shows the average with a decimal comma and the count" do
    rated_by("Andi", stars: 5)
    rated_by("Sari", stars: 4)

    get product_url(@product)

    assert_select "#rating", text: /4,5/
    assert_select "#rating", text: /\(2 rating\)/
  end

  # ---- who sees the form ----

  test "guest sees a login link and no form" do
    get product_url(@product)

    assert_select "#rating form", count: 0
    assert_select "#rating a[href=?]", new_session_path
  end

  test "signed-in user without a completed order sees no form" do
    sign_in_as User.create!(name: "Sari", email_address: "sari@example.com", password: "password")

    get product_url(@product)

    assert_select "#rating form", count: 0
    assert_select "#rating", text: /Rating dibuka setelah pesanan selesai/
  end

  test "completed buyer sees an empty form that creates a rating" do
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form[action=?]", product_rating_path(@product)
    assert_select "#rating form input[name=_method]", count: 0   # plain POST
    assert_select "#rating form input[type=submit][value=?]", "Beri Rating"
  end

  test "completed buyer with a rating gets the form pre-filled as an update" do
    Rating.create!(user: @buyer, product: @product, stars: 3, body: "Lumayan")
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form input[name=_method][value=patch]"
    assert_select "#rating form input[type=radio][value='3'][checked]"
    assert_select "#rating form textarea", text: /Lumayan/
    assert_select "#rating form input[type=submit][value=?]", "Ubah Rating"
  end

  # ---- written reviews ----

  test "reviews list only shows ratings with text, newest first, with masked names" do
    rated_by("Andi", stars: 5, body: "Lama", created_at: 2.days.ago)
    rated_by("Sari", stars: 4, body: "Baru", created_at: 1.day.ago)
    rated_by("Tono", stars: 1)   # stars only

    get product_url(@product)

    reviews = css_select("#rating .review-card")
    assert_equal 2, reviews.size
    assert_match(/Sa\*\*\*/, reviews.first.text)
    assert_match(/Baru/, reviews.first.text)
    assert_no_match(/Tono|To\*\*\*/, response.body)
    assert_no_match(/Sari/, css_select("#rating .review-card").text)
  end

  test "review text is escaped, never run as HTML" do
    rated_by("Andi", stars: 5, body: "<script>alert(1)</script>")

    get product_url(@product)

    assert_select "#rating .review-card script", count: 0
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "reviews are paginated five per page" do
    6.times { |i| rated_by("User#{i}", stars: 4, body: "Ulasan #{i}", created_at: i.hours.ago) }

    get product_url(@product)
    assert_select "#rating .review-card", 5

    get product_url(@product, reviews_page: 2)
    assert_select "#rating .review-card", 1
  end

  test "odd page numbers do not break the page" do
    rated_by("Andi", stars: 5, body: "Bagus")

    get product_url(@product, reviews_page: "abc")
    assert_response :success

    get product_url(@product, reviews_page: 999)
    assert_response :success
  end
end
