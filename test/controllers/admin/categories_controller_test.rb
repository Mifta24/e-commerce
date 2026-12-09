require "test_helper"

# Category management in the admin area (/admin/categories).
# (These cases used to live in the public categories test, from before CRUD moved to /admin.)
class Admin::CategoriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @category = Category.create!(name: "Sepatu")
  end

  test "a customer cannot open the admin category pages" do
    sign_in_as @customer

    get admin_categories_path

    assert_redirected_to root_path
  end

  test "admin sees the list, the new form and the edit form" do
    sign_in_as @admin

    get admin_categories_path
    assert_response :success
    assert_includes response.body, "Sepatu"

    get new_admin_category_path
    assert_response :success

    get edit_admin_category_path(@category)
    assert_response :success
  end

  test "admin creates a category" do
    sign_in_as @admin

    assert_difference "Category.count", 1 do
      post admin_categories_path, params: { category: { name: "Kategori Baru" } }
    end

    assert_redirected_to admin_categories_path
  end

  test "a blank name re-renders the form with errors" do
    sign_in_as @admin

    assert_no_difference "Category.count" do
      post admin_categories_path, params: { category: { name: "" } }
    end

    assert_response :unprocessable_entity
    assert_select ".alert-danger", /Gagal menyimpan/
  end

  test "admin renames a category" do
    sign_in_as @admin

    patch admin_category_path(@category), params: { category: { name: "Sepatu Lari" } }

    assert_redirected_to admin_categories_path
    assert_equal "Sepatu Lari", @category.reload.name
  end

  # Deleting a category keeps its products; they just lose the category (dependent: :nullify).
  test "deleting a category keeps its products" do
    product = Product.create!(name: "Sneakers", price: 1000, stock: 1, category: @category)
    sign_in_as @admin

    assert_difference "Category.count", -1 do
      delete admin_category_path(@category)
    end

    assert_redirected_to admin_categories_path
    assert_nil product.reload.category_id
  end
end
