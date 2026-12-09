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
end
