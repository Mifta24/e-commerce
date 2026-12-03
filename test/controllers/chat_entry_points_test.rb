require "test_helper"

# Pintu masuk chat: pengguna tidak perlu mengetik URL /conversation sendiri
class ChatEntryPointsTest < ActionDispatch::IntegrationTest
  setup do
    @pembeli = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @produk = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "halaman produk menaut ke chat dengan konteks produk itu" do
    sign_in_as @pembeli

    get product_path(@produk)

    assert_select "a[href=?]", conversation_path(product_id: @produk.id), text: /Tanya penjual/
  end

  test "tamu juga melihat tombol tanya penjual, lalu diminta login saat mengikutinya" do
    get product_path(@produk)
    assert_select "a[href=?]", conversation_path(product_id: @produk.id), text: /Tanya penjual/

    get conversation_path(product_id: @produk.id)
    assert_redirected_to new_session_path
  end

  test "halaman pesanan menaut ke chat dengan konteks pesanan itu" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    sign_in_as @pembeli

    get order_path(pesanan)

    assert_select "a[href=?]", conversation_path(order_id: pesanan.id), text: /Tanya soal pesanan ini/
  end

  test "ikon chat di navbar pembeli menuju chatnya" do
    sign_in_as @pembeli

    get root_path

    assert_select "nav.site-nav a[title=Chat][aria-label=Chat][href=?]", conversation_path
    assert_select "nav.site-nav a[href=?]", admin_conversations_path, false
  end

  test "ikon chat di navbar admin menuju inbox" do
    sign_in_as @admin

    get root_path

    assert_select "nav.site-nav a[title=Chat][href=?]", admin_conversations_path
    assert_select "nav.site-nav a[href=?]", conversation_path, false
  end

  test "tamu juga melihat ikon chat di navbar" do
    get root_path

    assert_select "nav.site-nav a[title=Chat][href=?]", conversation_path
  end
end
