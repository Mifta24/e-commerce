require "test_helper"

# The PUBLIC category pages (index and show). Creating, editing and deleting categories
# is an admin job: see test/controllers/admin/categories_controller_test.rb.
#
# (Rewritten from the original scaffold test: it used fixtures, which are disabled in this project,
#  and tested CRUD routes that moved to /admin.)
class CategoriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    Product.destroy_all
    @category = Category.create!(name: "Sepatu")
  end

  test "index shows category cards with product counts" do
    Product.create!(name: "Sneakers", price: 1000, stock: 1, category: @category)

    get categories_path

    assert_response :success
    assert_select ".category-card", Category.count
    assert_select "#category_#{@category.id} .category-count", "1 produk"
  end

  test "show lists the products of the category" do
    Product.create!(name: "Sneakers", price: 1000, stock: 1, category: @category)
    Product.create!(name: "Lainnya", price: 1000, stock: 1)

    get category_path(@category)

    assert_response :success
    assert_select ".pick", 1
    assert_select ".pick-name", "Sneakers"
  end

  # Creating/editing exists only under /admin.
  test "there are no public routes to create or change categories" do
    helpers = Rails.application.routes.url_helpers

    assert_not helpers.respond_to?(:new_category_path)
    assert_not helpers.respond_to?(:edit_category_path)
  end

  # ---- category page pagination (Week 21, Day 3): a category with thousands of products must not render them all ----

  # `count` more products in the category, all created in the same instant on purpose: the order
  # between them can only come from a tie-breaker (a page boundary must never repeat or skip a product)
  def add_category_products(count)
    freeze_time do
      count.times { |i| Product.create!(name: "Sepatu #{Product.count}-#{i}", price: 1000, stock: 1, category: @category) }
    end
  end

  def card_links
    css_select(".pick a.btn").map { |link| link["href"] }
  end

  test "show lists 12 products per page" do
    add_category_products(14)

    get category_path(@category)
    assert_response :success
    assert_select ".pick", 12

    get category_path(@category, page: 2)
    assert_select ".pick", 2
  end

  test "show links to the next page only when there is one" do
    add_category_products(12)
    get category_path(@category)
    assert_select "a[href=?]", category_path(@category, page: 2), count: 0

    add_category_products(1)
    get category_path(@category)
    assert_select "a[href=?]", category_path(@category, page: 2)
  end

  test "show keeps newest first across pages without repeating a product" do
    add_category_products(14)
    expected = @category.products.order(created_at: :desc, id: :desc).map { |product| product_path(product) }

    get category_path(@category)
    first_page = card_links
    get category_path(@category, page: 2)
    second_page = card_links

    assert_equal expected, first_page + second_page
    assert_equal 14, (first_page + second_page).uniq.size, "a product appeared twice or went missing"
  end

  test "show header counts all the products of the category, not just the page" do
    add_category_products(14)

    get category_path(@category)

    assert_select ".eyebrow", text: /14 produk/
  end
end
