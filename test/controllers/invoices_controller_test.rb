require "test_helper"

class InvoicesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    sign_in_as @user
  end

  # pesanan jadi paid dengan pembayaran gateway yang confirmed
  def lunasi(pesanan)
    pesanan.payments.create!(channel: :gateway, status: :confirmed, amount: pesanan.total,
                             external_id: "ch_#{SecureRandom.hex(4)}", paid_at: Time.current)
    pesanan.update!(status: :paid)
  end

  test "invoice pesanan yang belum dibayar bisa dibuka dan berlabel Belum dibayar" do
    get order_invoice_path(@order)

    assert_response :success
    assert_select "h1", text: "INVOICE"
    assert_includes response.body, @order.invoice_number
    assert_select "td", text: "Produk A"
    assert_select "th", text: /Rp10\.000/
    assert_includes response.body, "Belum dibayar"
    assert_not_includes response.body, "Lunas"
  end

  test "invoice pesanan yang belum dibayar menampilkan tenggat pembayaran" do
    get order_invoice_path(@order)

    assert_includes response.body, @order.payment_deadline.strftime("%d-%m-%Y")
  end

  test "invoice pesanan yang belum dibayar tidak menampilkan metode pembayaran" do
    get order_invoice_path(@order)

    assert_not_includes response.body, "Metode pembayaran"
  end

  test "invoice pesanan yang sudah dibayar berlabel Lunas dan menampilkan metode pembayaran" do
    lunasi(@order)

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Lunas"
    assert_not_includes response.body, "Belum dibayar"
    assert_select "strong", text: "Pembayaran online"
  end

  test "nomor invoice di halaman sama sebelum dan sesudah dibayar" do
    get order_invoice_path(@order)
    assert_includes response.body, @order.invoice_number

    lunasi(@order)
    get order_invoice_path(@order)
    assert_includes response.body, @order.invoice_number
  end

  test "invoice tampil untuk pesanan yang sudah dikirim dan selesai" do
    lunasi(@order)
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
    get order_invoice_path(@order)
    assert_response :success

    @order.update!(status: :completed, completed_at: Time.current)
    get order_invoice_path(@order)
    assert_response :success
    assert_includes response.body, "Lunas"
  end

  test "invoice pesanan yang dibatalkan sebelum dibayar berlabel Dibatalkan" do
    @order.cancel

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Dibatalkan"
    assert_not_includes response.body, "Belum dibayar"
    assert_not_includes response.body, "Lunas"
  end

  test "invoice pesanan yang dibatalkan setelah dibayar berlabel Dibatalkan" do
    lunasi(@order)
    @order.cancel

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Dibatalkan"
    assert_not_includes response.body, "Lunas"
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

  test "halaman pesanan menampilkan link invoice walau belum dibayar" do
    get order_path(@order)

    assert_select "a[href=?]", order_invoice_path(@order), text: /invoice/i
    assert_includes response.body, @order.invoice_number
  end

  test "halaman pesanan yang sudah dibayar tetap menampilkan link invoice" do
    lunasi(@order)

    get order_path(@order)

    assert_select "a[href=?]", order_invoice_path(@order), text: /invoice/i
  end
end
