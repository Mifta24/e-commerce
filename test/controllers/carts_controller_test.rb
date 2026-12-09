require "test_helper"

# The cart page (/cart). There is only one route now: show. Items are added/changed/removed through
# CartItemsController (see cart_items_controller_test.rb). A guest has a cart too, found by a signed cookie.
#
# (Rewritten from the original scaffold test, which tested index/new/create/edit/update/destroy
#  routes that no longer exist, using fixtures that are disabled in this project.)
class CartsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
  end

  test "a guest without a cart sees an empty cart" do
    get cart_path

    assert_response :success
    assert_includes response.body, "Keranjang kamu masih kosong"
  end

  test "a logged-in user sees the items in their cart" do
    Cart.create!(user: @user).add_product(@product, 2)
    sign_in_as @user

    get cart_path

    assert_response :success
    assert_includes response.body, "Sneakers"
  end

  # Each user only ever sees their own cart: there is no cart id in the URL to guess.
  test "a user does not see another user's cart" do
    other = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    Cart.create!(user: other).add_product(@product, 1)
    sign_in_as @user

    get cart_path

    assert_includes response.body, "Keranjang kamu masih kosong"
    assert_not_includes response.body, "Sneakers"
  end

  test "the old scaffold routes are gone" do
    helpers = Rails.application.routes.url_helpers

    assert_not helpers.respond_to?(:carts_path)
    assert_not helpers.respond_to?(:new_cart_path)
  end
end
