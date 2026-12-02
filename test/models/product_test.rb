require "test_helper"

class ProductTest < ActiveSupport::TestCase
  # test "the truth" do
  #   assert true
  # end

  # ---- produk terlaris tidak menghitung pesanan yang direfund (retur tahap 5, Task 3) ----

  test "top_of_the_month tidak menghitung penjualan dari pesanan yang direfund" do
    pembeli  = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    laris    = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    biasa    = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    direfund = buat_pesanan_selesai(user: pembeli, produk: laris)
    direfund.order_items.first.update_columns(quantity: 5)
    buat_refund(direfund)
    buat_pesanan_selesai(user: pembeli, produk: biasa)

    assert_equal biasa, Product.top_of_the_month
  end

  test "top_of_the_month tetap memilih produk dengan penjualan terbanyak bila tidak ada refund" do
    pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    laris   = Product.create!(name: "Produk Laris", price: 10_000, stock: 50)
    biasa   = Product.create!(name: "Produk Biasa", price: 10_000, stock: 50)

    pesanan = buat_pesanan_selesai(user: pembeli, produk: laris)
    pesanan.order_items.first.update_columns(quantity: 5)
    buat_pesanan_selesai(user: pembeli, produk: biasa)

    assert_equal laris, Product.top_of_the_month
  end
end
