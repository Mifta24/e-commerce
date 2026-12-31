require "test_helper"

class FavoritesControllerTest < ActionDispatch::IntegrationTest
  setup do
    Product.destroy_all
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    sign_in_as @user
  end

  # favorites for `count` new products; all created in the same instant on purpose, so the order
  # between them can only come from a tie-breaker (a page boundary must never repeat or skip a product)
  def favorite_products(count)
    freeze_time do
      Array.new(count) do |i|
        product = Product.create!(name: "Favorit #{Product.count}-#{i}", price: 10_000, stock: 5)
        @user.favorites.create!(product: product)
        product
      end
    end
  end

  # product page links of the cards on the current page, in the order shown
  def card_links
    css_select(".pick a.btn").map { |link| link["href"] }
  end

  test "favorites page shows 12 products per page" do
    favorite_products(14)

    get favorites_path
    assert_response :success
    assert_select ".pick", 12

    get favorites_path(page: 2)
    assert_select ".pick", 2
  end

  test "favorites page links to the next page only when there is one" do
    favorite_products(12)
    get favorites_path
    assert_select "a[href=?]", favorites_path(page: 2), count: 0

    favorite_products(1)
    get favorites_path
    assert_select "a[href=?]", favorites_path(page: 2)
  end

  test "favorites page shows the most recently favorited first, across pages, without repeating a product" do
    products = favorite_products(14)
    expected = @user.favorites.order(id: :desc).map { |favorite| product_path(favorite.product) }

    get favorites_path
    first_page = card_links
    get favorites_path(page: 2)
    second_page = card_links

    assert_equal expected, first_page + second_page
    assert_equal 14, (first_page + second_page).uniq.size, "a product appeared twice or went missing"
    assert_equal product_path(products.last), first_page.first
  end

  test "favorites page without favorites shows the empty state" do
    get favorites_path

    assert_response :success
    assert_select ".pick", 0
    assert_select "p", text: "Belum ada produk favorit."
  end

  # ---- the heart buttons and the navbar badge (they used to load every favorite of the user on every page) ----

  def navbar_badge
    css_select("a[href='#{favorites_path}'] .nav-badge").first&.text&.strip
  end

  test "navbar badge counts all favorites of the user, not just those on the page" do
    favorite_products(14)

    get favorites_path
    assert_equal "14", navbar_badge

    get orders_path
    assert_equal "14", navbar_badge
  end

  test "navbar shows no badge without favorites" do
    get orders_path

    assert_nil navbar_badge
  end

  test "hearts are filled for favorited products and empty for the others, on every page with cards" do
    category = Category.create!(name: "Sepatu")
    liked = Product.create!(name: "Disukai", price: 1000, stock: 1, category: category)
    other = Product.create!(name: "Biasa", price: 1000, stock: 1, category: category)
    @user.favorites.create!(product: liked)
    favorite_products(30) # many other favorites that are NOT on these pages

    [ products_path, category_path(category), root_path ].each do |path|
      get path
      assert_response :success
      assert_select ".fav-btn--on", { minimum: 1 }, "#{path}: the favorited product should show a filled heart"
      assert_select "form[action=?] .fav-btn--on", favorite_path(@user.favorites.find_by(product: liked)), { minimum: 1 }, "#{path}: wrong heart for the favorited product" unless path == root_path
      assert_select "form[action=?]", favorites_path(product_id: other.id), { minimum: 1 }, "#{path}: the other product should offer 'add to favorites'" unless path == root_path
    end

    get product_path(liked)
    assert_select ".fav-btn--on", 1

    get product_path(other)
    assert_select ".fav-btn--on", 0
  end

  test "favorites page 2 shows filled hearts on all its cards" do
    favorite_products(14)

    get favorites_path(page: 2)

    assert_select ".pick", 2
    assert_select ".fav-btn--on", 2
  end
end
