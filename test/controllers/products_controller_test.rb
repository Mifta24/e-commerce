require "test_helper"

class ProductsControllerTest < ActionDispatch::IntegrationTest
  setup do
    Product.destroy_all
    @shoes = Category.create!(name: "Sepatu")
    @clothes = Category.create!(name: "Baju")
    @sneakers = Product.create!(name: "Sneakers", description: "Nyaman dipakai", price: 80_000, stock: 3, category: @shoes)
    @shirt = Product.create!(name: "Kemeja", price: 50_000, stock: 0, category: @clothes)
  end

  test "index shows a card per product with formatted price" do
    get products_url
    assert_response :success
    assert_select ".pick", 2
    assert_select ".pick-price", /Rp80\.000/
  end

  test "index marks out-of-stock products" do
    get products_url
    assert_select ".pill-tag--danger", "Habis"
  end

  test "index can be filtered by category" do
    get products_url(category: @shoes.id)
    assert_select ".pick", 1
    assert_select ".pick-name", "Sneakers"
    assert_select ".filter-pill.active", "Sepatu"
  end

  test "index falls back to all products for an unknown category" do
    get products_url(category: 999_999)
    assert_select ".pick", 2
    assert_select ".filter-pill.active", "Semua"
  end

  test "show displays product details" do
    get product_url(@sneakers)
    assert_response :success
    assert_select "h1", /Sneakers/
    assert_select ".detail-price", "Rp80.000"
    assert_select "a[href=?]", category_path(@shoes)
  end

  # Creating, editing and deleting products is an admin job: see test/controllers/admin/products_controller_test.rb.

  # ---- stage 4: stars on the product card ----
  # The card only reads the cached columns, so the tests set them directly.

  def rated(product, count:, sum:)
    product.update_columns(ratings_count: count, ratings_stars_sum: sum)
    product
  end

  # the .pick card whose name is `name`
  def card_for(name)
    css_select(".pick").find { |card| card.at_css(".pick-name")&.text&.strip == name } or flunk "no card for #{name}"
  end

  # number of SQL queries on the ratings table during one request.
  # Only ratings: image attachments have their own, older N+1 on this page.
  def count_rating_queries
    count = 0
    counter = ->(*, payload) { count += 1 if payload[:sql].include?('"ratings"') }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end

  test "card shows the average and count of rated products" do
    rated(@sneakers, count: 2, sum: 9)

    get products_url

    card = card_for("Sneakers")
    assert_match(/★\s*4,5\s*\(2\)/, card.text.squish)
    assert card.at_css("[aria-label='Rating 4,5 dari 5, 2 rating']"), "the stars need a readable label"
  end

  test "card rounds the average to one decimal with a comma" do
    rated(@sneakers, count: 3, sum: 14)   # 4.666...

    get products_url

    assert_match(/★\s*4,7\s*\(3\)/, card_for("Sneakers").text.squish)
  end

  test "card of a product without ratings shows no stars" do
    rated(@sneakers, count: 2, sum: 9)

    get products_url

    assert_no_match(/★/, card_for("Kemeja").text)
  end

  test "rating on cards does not query the ratings table" do
    rated(@sneakers, count: 2, sum: 9)
    rated(@shirt, count: 1, sum: 5)
    4.times { |i| rated(Product.create!(name: "Produk #{i}", price: 10_000, stock: 1), count: i + 1, sum: 4 * (i + 1)) }

    assert_equal 0, count_rating_queries { get products_url },
                 "the card must read ratings_count/ratings_stars_sum, not query the ratings table"
  end

  test "category page shows the stars too" do
    rated(@sneakers, count: 2, sum: 9)

    get category_url(@shoes)

    assert_match(/★\s*4,5\s*\(2\)/, card_for("Sneakers").text.squish)
  end

  test "home page shows the stars too" do
    rated(@sneakers, count: 2, sum: 9)

    get root_url

    assert_match(/★\s*4,5\s*\(2\)/, card_for("Sneakers").text.squish)
  end

  test "favorites page shows the stars too" do
    rated(@sneakers, count: 2, sum: 9)
    user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    Favorite.create!(user: user, product: @sneakers)
    sign_in_as user

    get favorites_url

    assert_match(/★\s*4,5\s*\(2\)/, card_for("Sneakers").text.squish)
  end

  # ---- stage 4: sort by rating and filter 4 stars and up ----

  # product names in the order the cards are shown
  def card_names
    css_select(".pick-name").map { |name| name.text.strip }
  end

  # query parameters of the filter pill with exactly this text
  def pill_params(text)
    pill = css_select("a.filter-pill").find { |link| link.text.strip == text } or flunk "no pill #{text.inspect}"
    Rack::Utils.parse_query(URI.parse(pill["href"]).query.to_s)
  end

  def active_pills
    css_select("a.filter-pill.active").map { |link| link.text.strip }
  end

  def new_product(name, count:, sum:, category: @shoes)
    rated(Product.create!(name: name, price: 10_000, stock: 1, category: category), count: count, sum: sum)
  end

  test "sort=rating orders by weighted score with unrated products last" do
    one_perfect = new_product("Satu Sempurna", count: 1, sum: 5)     # score 3.33
    many_good   = new_product("Banyak Bagus", count: 10, sum: 47)    # score 4.13
    bad         = new_product("Jelek", count: 10, sum: 20)           # score 2.33

    get products_url(sort: "rating")

    assert_equal [ many_good.name, one_perfect.name, bad.name ], card_names.first(3)
    assert_equal %w[Kemeja Sneakers].sort, card_names.last(2).sort   # unrated last
    assert_includes active_pills, "Rating tertinggi"
  end

  test "default order stays newest first, even with ratings" do
    new_product("Lama Bagus", count: 10, sum: 50).update_column(:created_at, 1.year.ago)
    newest = new_product("Baru Biasa", count: 1, sum: 3)

    get products_url

    assert_equal newest.name, card_names.first
    assert_equal "Lama Bagus", card_names.last
    assert_includes active_pills, "Terbaru"
  end

  test "min_rating=4 shows only products rated 4 and above" do
    new_product("Bagus", count: 10, sum: 47)        # 4.7
    new_product("Pas Empat", count: 20, sum: 79)    # 3.95 -> shown as 4,0
    new_product("Biasa", count: 10, sum: 35)        # 3.5

    get products_url(min_rating: 4)

    assert_equal %w[Bagus Pas\ Empat].sort, card_names.sort
    assert_includes active_pills, "★ 4 ke atas"
  end

  test "min_rating with no match says there are no products" do
    get products_url(min_rating: 4)

    assert_response :success
    assert_select ".pick", 0
  end

  test "sort and filter combine with search and category" do
    match = new_product("Sepatu Lari", count: 5, sum: 24, category: @shoes)
    new_product("Sepatu Butut", count: 5, sum: 10, category: @shoes)          # below 4
    new_product("Sepatu Kemeja", count: 5, sum: 24, category: @clothes)       # other category
    new_product("Sandal", count: 5, sum: 24, category: @shoes)                # does not match the search

    get products_url(q: "Sepatu", category: @shoes.id, sort: "rating", min_rating: 4)

    assert_equal [ match.name ], card_names
  end

  test "sort pills keep search, category, and the 4-star filter" do
    get products_url(q: "Sep", category: @shoes.id, min_rating: 4)

    assert_equal({ "q" => "Sep", "category" => @shoes.id.to_s, "min_rating" => "4", "sort" => "rating" },
                 pill_params("Rating tertinggi"))
    assert_equal({ "q" => "Sep", "category" => @shoes.id.to_s, "min_rating" => "4" }, pill_params("Terbaru"))
  end

  test "category pills keep search, sort, and the 4-star filter" do
    get products_url(q: "Sep", sort: "rating", min_rating: 4)

    assert_equal({ "q" => "Sep", "category" => @clothes.id.to_s, "sort" => "rating", "min_rating" => "4" },
                 pill_params("Baju"))
    assert_equal({ "q" => "Sep", "sort" => "rating", "min_rating" => "4" }, pill_params("Semua"))
  end

  test "the 4-star pill turns the filter on, and off again when active" do
    get products_url(sort: "rating", category: @shoes.id)
    assert_equal({ "sort" => "rating", "category" => @shoes.id.to_s, "min_rating" => "4" }, pill_params("★ 4 ke atas"))
    assert_not_includes active_pills, "★ 4 ke atas"

    get products_url(sort: "rating", category: @shoes.id, min_rating: 4)
    assert_equal({ "sort" => "rating", "category" => @shoes.id.to_s }, pill_params("★ 4 ke atas"))
    assert_includes active_pills, "★ 4 ke atas"
  end

  test "clearing the search keeps sort and the 4-star filter" do
    get products_url(q: "Sep", sort: "rating", min_rating: 4)

    link = css_select("a").find { |a| a.text.strip == "Hapus pencarian" } or flunk "no clear-search link"
    assert_equal({ "sort" => "rating", "min_rating" => "4" }, Rack::Utils.parse_query(URI.parse(link["href"]).query.to_s))
  end

  test "odd sort and min_rating values are ignored" do
    new_product("Jelek", count: 10, sum: 20)

    [ { sort: "abc" }, { sort: "rating; DROP TABLE products" }, { min_rating: 9 }, { min_rating: "abc" }, { min_rating: 3 } ].each do |params|
      get products_url(params)

      assert_response :success, "#{params} should not break the page"
      assert_equal 3, card_names.size, "#{params} should not filter anything"
      assert_includes active_pills, "Terbaru" unless params[:sort] == "rating"
    end
  end

  test "pagination keeps sort and the 4-star filter" do
    13.times { |i| new_product("Bagus #{i}", count: 5, sum: 24) }

    get products_url(sort: "rating", min_rating: 4)

    page_two = css_select("a").find { |a| a["href"].to_s.include?("page=2") } or flunk "no link to page 2"
    query = Rack::Utils.parse_query(URI.parse(page_two["href"]).query.to_s)
    assert_equal [ "rating", "4" ], query.values_at("sort", "min_rating")
  end
end
