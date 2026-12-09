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
end
