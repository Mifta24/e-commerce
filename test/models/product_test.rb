require "test_helper"

class ProductTest < ActiveSupport::TestCase
  # test "the truth" do
  #   assert true
  # end

  # ---- best-selling product ignores refunded orders (returns stage 5, Task 3) ----

  test "top_of_the_month does not count sales from refunded orders" do
    buyer    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    popular  = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    ordinary = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    refunded = create_completed_order(user: buyer, product: popular)
    refunded.order_items.first.update_columns(quantity: 5)
    create_refund(refunded)
    create_completed_order(user: buyer, product: ordinary)

    assert_equal ordinary, Product.top_of_the_month
  end

  test "top_of_the_month still picks the product with the most sales when there are no refunds" do
    buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    popular = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    ordinary = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    order = create_completed_order(user: buyer, product: popular)
    order.order_items.first.update_columns(quantity: 5)
    create_completed_order(user: buyer, product: ordinary)

    assert_equal popular, Product.top_of_the_month
  end
end
