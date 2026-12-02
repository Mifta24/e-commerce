require "test_helper"

class OnlinePaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    sign_in_as @user
  end

  test "memulai pembayaran online membuat Payment waiting dan mengalihkan ke halaman gateway" do
    assert_difference -> { Payment.count }, 1 do
      post order_online_payment_path(@order)
    end

    payment = @order.payments.last
    assert payment.gateway?
    assert payment.waiting?
    assert_match(/\Ach_/, payment.external_id)
    assert_redirected_to "/fake_gateway/charges/#{payment.external_id}"
    assert_equal order_url(@order), FakeGateway::Charge.find_by!(external_id: payment.external_id).return_url
  end

  test "menekan bayar online dua kali hanya membuat satu pembayaran" do
    post order_online_payment_path(@order)

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
  end

  test "pesanan milik user lain tidak ditemukan" do
    sign_out
    sign_in_as @lain

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end
    assert_response :not_found
  end

  test "pesanan yang sudah dibayar tidak bisa dibayar lagi" do
    @order.update!(status: :paid)

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
  end

  test "tanpa login diarahkan ke halaman login" do
    sign_out

    post order_online_payment_path(@order)

    assert_redirected_to new_session_path
  end

  test "halaman pesanan menawarkan bayar online di samping transfer manual" do
    get order_path(@order)

    assert_select "button, input[type=submit]", text: /Bayar online/
    assert_select "form[action=?]", order_payments_path(@order) # form unggah bukti manual tetap ada
  end

  test "setelah pembayaran online dibuat, halaman pesanan menunggu dan memuat tautan lanjutkan" do
    post order_online_payment_path(@order)
    payment = @order.payments.last

    get order_path(@order)

    assert_select "body", text: /Menunggu pembayaran online/
    assert_select "a[href=?]", payment.pay_url, text: /Lanjutkan pembayaran/
    assert_select "form[action=?]", order_payments_path(@order), count: 0
  end

  test "pembayaran online yang gagal dibuat memunculkan alasan dan boleh dicoba lagi" do
    @order.payments.create!(channel: :gateway, status: :failed, amount: 10_000, failure_reason: "Gateway sedang gangguan")

    get order_path(@order)

    assert_select "body", text: /Gateway sedang gangguan/
    assert_select "button, input[type=submit]", text: /Bayar online/
  end

  test "pembayaran waiting tanpa pay_url tidak menampilkan tautan kosong" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000)

    get order_path(@order)

    assert_select "body", text: /Menunggu pembayaran online/
    assert_select "a", text: /Lanjutkan pembayaran/, count: 0
  end
end
