require "test_helper"

class Admin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin  = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    sign_in_as @admin
  end

  # dua angka ringkas pertama di dasbor: pendapatan (rupiah) dan jumlah pesanan dibayar
  def angka_ringkas
    css_select(".fs-4.fw-semibold").map { |el| el.text.strip }
  end

  test "pendapatan dan jumlah pesanan di dasbor tidak menghitung pesanan yang direfund" do
    buat_pesanan_selesai
    direfund = buat_pesanan_selesai
    direfund.update_columns(total: 70_000)
    buat_refund(direfund)

    get admin_root_path

    assert_response :success
    pendapatan, jumlah = angka_ringkas.first(2)
    assert_equal "Rp10.000", pendapatan
    assert_equal "1", jumlah
  end

  test "pesanan dengan refund failed tetap dihitung di dasbor" do
    gagal = buat_pesanan_selesai
    buat_refund(gagal, status: :failed)

    get admin_root_path

    pendapatan, jumlah = angka_ringkas.first(2)
    assert_equal "Rp10.000", pendapatan
    assert_equal "1", jumlah
  end

  test "dasbor tanpa pesanan menampilkan nol" do
    get admin_root_path

    pendapatan, jumlah = angka_ringkas.first(2)
    assert_equal "Rp0", pendapatan
    assert_equal "0", jumlah
  end
end
