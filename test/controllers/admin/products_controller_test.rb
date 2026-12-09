require "test_helper"

# Product management in the admin area (/admin/products).
# (These cases used to live in the public products test, from before CRUD moved to /admin.)
class Admin::ProductsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @sneakers = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
  end

  test "a customer cannot open the admin product pages" do
    sign_in_as @customer

    get admin_products_path

    assert_redirected_to root_path
  end

  test "new and edit render the form" do
    sign_in_as @admin

    get new_admin_product_path
    assert_response :success
    assert_select "form.form-card"

    get edit_admin_product_path(@sneakers)
    assert_response :success
    assert_select "form.form-card input[name='product[name]'][value=Sneakers]"
  end

  test "create with valid params adds the product" do
    sign_in_as @admin

    assert_difference "Product.count", 1 do
      post admin_products_path, params: { product: { name: "Topi", price: 1000, stock: 1 } }
    end

    assert_redirected_to admin_products_path
    follow_redirect!
    assert_select ".flash", /Produk berhasil dibuat/
  end

  test "create with invalid params re-renders the form with errors" do
    sign_in_as @admin

    assert_no_difference "Product.count" do
      post admin_products_path, params: { product: { name: "", price: 1000, stock: 1 } }
    end

    assert_response :unprocessable_entity
    assert_select ".alert-danger", /Gagal menyimpan/
  end

  test "update changes the product" do
    sign_in_as @admin

    patch admin_product_path(@sneakers), params: { product: { name: "Sneakers Baru" } }

    assert_redirected_to admin_products_path
    assert_equal "Sneakers Baru", @sneakers.reload.name
  end

  test "destroy removes a product that was never ordered" do
    sign_in_as @admin

    assert_difference "Product.count", -1 do
      delete admin_product_path(@sneakers)
    end

    assert_redirected_to admin_products_path
  end

  # Order history must keep pointing at the product, so an ordered product cannot be deleted.
  test "destroy refuses a product that was already ordered" do
    create_order(user: @customer, product: @sneakers)
    sign_in_as @admin

    assert_no_difference "Product.count" do
      delete admin_product_path(@sneakers)
    end

    assert_redirected_to admin_products_path
    follow_redirect!
    assert_select ".flash", /tidak bisa dihapus/
  end
end
