require "test_helper"

class PaymentTest < ActiveSupport::TestCase
  # test untuk
  setup do
  @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  # test "pembayaran gateway valid tanpa bukti dan pengirim" do
test "pembayaran gateway valid tanpa bukti dan pengirim" do
  payment = Payment.new(order: @order, channel: :gateway, status: :waiting, amount: 10_000)
  assert payment.valid?
end
end
