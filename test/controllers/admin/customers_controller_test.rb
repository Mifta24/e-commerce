require "test_helper"

class Admin::CustomersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin  = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    sign_in_as @admin

    buat_pesanan_selesai
    buat_pesanan_selesai.tap { |pesanan| buat_refund(pesanan, status: :succeeded) }
  end

  test "daftar pelanggan menampilkan total belanja tanpa pesanan yang direfund" do
    get admin_customers_path

    assert_response :success
    baris = css_select("tr").find { |tr| tr.text.include?("budi@example.com") }
    assert_not_nil baris, "baris pelanggan harus ada"
    jumlah, total = baris.css("td.text-end").first(2).map { |td| td.text.strip }
    assert_equal "2", jumlah, "jumlah pesanan tetap menghitung semua"
    assert_equal "Rp10.000", total
  end

  test "detail pelanggan menampilkan total belanja tanpa pesanan yang direfund" do
    get admin_customer_path(@user)

    assert_response :success
    total, jumlah = css_select(".fs-4.fw-semibold").first(2).map { |el| el.text.strip }
    assert_equal "Rp10.000", total
    assert_equal "2", jumlah
  end

  test "urut berdasarkan belanja memakai total yang sudah mengecualikan refund" do
    menengah = User.create!(name: "Menengah", email_address: "menengah@example.com", password: "password")
    kecil    = User.create!(name: "Kecil", email_address: "kecil@example.com", password: "password")
    buat_pesanan_selesai(user: menengah).update_columns(total: 100_000)
    buat_pesanan_selesai(user: kecil).update_columns(total: 5_000)
    mahal = buat_pesanan_selesai(user: @user)
    mahal.update_columns(total: 1_000_000)
    buat_refund(mahal) # Rp1.000.000 sudah direfund: tidak boleh membuat Budi menjadi yang teratas

    get admin_customers_path(urut: "belanja")

    nama = css_select("tbody tr td:first-child a").map { |a| a.text.strip }
    assert_equal [ "Menengah", "Budi", "Kecil" ], nama.first(3)
  end
end
