require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin  = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    sign_in_as @admin
  end

  test "admin melihat pembayaran gateway tanpa error" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_abc123")

    get admin_order_path(@order)

    assert_response :success
    assert_select "p", text: /Bayar online/
    assert_select "p", text: /ch_abc123/
  end
end
