require "test_helper"

class Admin::RatingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi Santoso", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Sneakers", price: 80_000, stock: 3)

    @visible_review = rate(@customer, stars: 5, body: "ulasan terlihat")
    @hidden_review  = rate(buyer("Sari"), stars: 1, body: "ulasan kasar", status: :hidden)
  end

  # a new customer with a completed order for @product
  def buyer(name)
    User.create!(name: name, email_address: "#{name.downcase}-#{SecureRandom.hex(3)}@example.com", password: "password").tap do |user|
      create_order(user: user, product: @product)
    end
  end

  def rate(user, photos: 0, **attributes)
    create_order(user: user, product: @product) unless user.purchased?(@product)
    Rating.new({ user: user, product: @product, stars: 4 }.merge(attributes)).tap do |rating|
      photos.times { |i| rating.photos.attach(uploaded_photo(name: "foto#{i}.png")) }
      rating.save!
    end
  end

  # ---- access ----

  test "guest is redirected to login" do
    get admin_ratings_url
    assert_redirected_to new_session_url
  end

  test "regular customer is denied access to the index" do
    sign_in_as @customer
    get admin_ratings_url
    assert_redirected_to root_url
  end

  # ---- list ----

  test "admin sees reviews with full name, email, and hidden content" do
    sign_in_as @admin

    get admin_ratings_url

    assert_response :success
    assert_includes response.body, "ulasan terlihat"
    assert_includes response.body, "ulasan kasar"
    assert_includes response.body, "Budi Santoso"        # not masked for the admin
    assert_includes response.body, "budi@example.com"
    assert_select "a[href=?]", product_path(@product, anchor: "rating")
  end

  test "review photos are shown as thumbnails" do
    rate(buyer("Tono"), photos: 2)   # photo-only review
    sign_in_as @admin

    get admin_ratings_url

    assert_select "img[alt='Foto ulasan']", 2
  end

  test "stars-only ratings are not listed" do
    rate(buyer("Tono"), stars: 3)
    sign_in_as @admin

    get admin_ratings_url

    assert_not_includes response.body, "Tono"
  end

  test "status filter shows only hidden reviews" do
    sign_in_as @admin

    get admin_ratings_url(status: "hidden")

    assert_includes response.body, "ulasan kasar"
    assert_not_includes response.body, "ulasan terlihat"
  end

  test "status filter shows only visible reviews" do
    sign_in_as @admin

    get admin_ratings_url(status: "visible")

    assert_includes response.body, "ulasan terlihat"
    assert_not_includes response.body, "ulasan kasar"
  end

  test "unknown status shows all" do
    sign_in_as @admin

    get admin_ratings_url(status: "rusak")

    assert_response :success
    assert_includes response.body, "ulasan terlihat"
    assert_includes response.body, "ulasan kasar"
  end

  test "newest review comes first" do
    @visible_review.update_column(:created_at, 2.days.ago)
    @hidden_review.update_column(:created_at, 1.day.ago)
    sign_in_as @admin

    get admin_ratings_url

    assert_operator response.body.index("ulasan kasar"), :<, response.body.index("ulasan terlihat")
  end

  test "list is paginated 20 per page" do
    20.times { |i| rate(buyer("Pembeli#{i}"), body: "ulasan #{i}") }   # 22 reviews in total
    sign_in_as @admin

    get admin_ratings_url
    first_page = css_select("button").count { |b| b.text.strip.in?(%w[Sembunyikan Tampilkan]) }
    get admin_ratings_url(page: 2)
    second_page = css_select("button").count { |b| b.text.strip.in?(%w[Sembunyikan Tampilkan]) }

    assert_equal [ 20, 2 ], [ first_page, second_page ]
  end

  test "empty list says so" do
    Rating.delete_all
    sign_in_as @admin

    get admin_ratings_url

    assert_includes response.body, "Belum ada ulasan."
  end

  test "sidebar links to the reviews page" do
    sign_in_as @admin

    get admin_ratings_url

    assert_select "a[href=?]", admin_ratings_path, text: /Ulasan/
  end

  # ---- hide and restore ----

  test "admin hides a review" do
    sign_in_as @admin

    patch hide_admin_rating_url(@visible_review)

    assert @visible_review.reload.hidden?
    assert_redirected_to admin_ratings_url
    assert_equal "Ulasan disembunyikan.", flash[:notice]
  end

  test "admin restores a review" do
    sign_in_as @admin

    patch restore_admin_rating_url(@hidden_review)

    assert @hidden_review.reload.visible?
    assert_redirected_to admin_ratings_url
    assert_equal "Ulasan ditampilkan kembali.", flash[:notice]
  end

  test "hide and restore buttons point to the right action" do
    sign_in_as @admin

    get admin_ratings_url

    assert_select "form[action=?]", hide_admin_rating_path(@visible_review)
    assert_select "form[action=?]", restore_admin_rating_path(@hidden_review)
    assert_select "form[action=?]", hide_admin_rating_path(@hidden_review), count: 0
  end

  test "customer cannot hide or restore a review" do
    sign_in_as @customer

    patch hide_admin_rating_url(@visible_review)
    assert @visible_review.reload.visible?
    patch restore_admin_rating_url(@hidden_review)
    assert @hidden_review.reload.hidden?
  end

  test "guest cannot hide a review" do
    patch hide_admin_rating_url(@visible_review)

    assert_redirected_to new_session_url
    assert @visible_review.reload.visible?
  end

  test "hiding a nonexistent review gives 404" do
    sign_in_as @admin

    patch hide_admin_rating_url(id: 0)

    assert_response :not_found
  end

  test "hiding does not change the product average or total" do
    before = Product.find(@product.id).then { |p| [ p.average_rating, p.ratings_total ] }
    sign_in_as @admin

    patch hide_admin_rating_url(@visible_review)

    after = Product.find(@product.id).then { |p| [ p.average_rating, p.ratings_total ] }
    assert_equal before, after
  end

  test "hidden review disappears from the product page, restored one comes back" do
    sign_in_as @admin
    patch hide_admin_rating_url(@visible_review)
    sign_out

    get product_url(@product)
    assert_not_includes response.body, "ulasan terlihat"

    sign_in_as @admin
    patch restore_admin_rating_url(@visible_review)
    sign_out

    get product_url(@product)
    assert_includes response.body, "ulasan terlihat"
  end
end
