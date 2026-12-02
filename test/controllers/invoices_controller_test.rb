require "test_helper"

class InvoicesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :paid)
    @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                            external_id: "ch_#{SecureRandom.hex(4)}", paid_at: Time.current)
    sign_in_as @user
  end

  test "pemilik pesanan yang sudah dibayar bisa melihat invoice" do
    get order_invoice_path(@order)

    assert_response :success
    assert_select "h1", text: "INVOICE"
    assert_select "*", text: /#{Regexp.escape(@order.invoice_number)}/
    assert_select "td", text: "Produk A"
    assert_select "th", text: /Rp10\.000/
    assert_select "strong", text: "Pembayaran online"
  end

  test "invoice tampil untuk pesanan yang sudah dikirim dan selesai" do
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
    get order_invoice_path(@order)
    assert_response :success

    @order.update!(status: :completed, completed_at: Time.current)
    get order_invoice_path(@order)
    assert_response :success
  end

  test "pesanan yang belum dibayar dialihkan ke halaman pesanan" do
    pending = buat_pesanan(user: @user, produk: @produk, status: :pending)

    get order_invoice_path(pending)

    assert_redirected_to order_path(pending)
    assert_equal "Invoice terbit setelah pesanan dibayar.", flash[:alert]
  end

  test "invoice pesanan yang dibatalkan setelah dibayar masih bisa dilihat dengan keterangan batal" do
    @order.cancel

    get order_invoice_path(@order)

    assert_response :success
    assert_select ".alert", text: /sudah dibatalkan/
  end

  test "pesanan milik orang lain tidak ditemukan" do
    sign_out
    sign_in_as @lain

    get order_invoice_path(@order)

    assert_response :not_found
  end

  test "tamu yang belum login diarahkan ke halaman login" do
    sign_out

    get order_invoice_path(@order)

    assert_redirected_to new_session_path
  end

  test "halaman pesanan menampilkan link invoice setelah dibayar" do
    get order_path(@order)

    assert_select "a[href=?]", order_invoice_path(@order), text: /invoice/i
  end

  test "halaman pesanan pending tidak menampilkan link invoice" do
    pending = buat_pesanan(user: @user, produk: @produk, status: :pending)

    get order_path(pending)

    assert_select "a[href=?]", order_invoice_path(pending), count: 0
  end
end
