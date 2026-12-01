require "test_helper"

class OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @charge = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
    sign_in_as @user
  end

  test "pelanggan bisa membatalkan pesanan yang pembayaran online-nya masih menunggu" do
    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan dibatalkan.", flash[:notice]
    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
    assert_equal 4, @produk.reload.stock
  end

  test "halaman pesanan dengan pembayaran waiting menawarkan tombol batalkan pesanan" do
    get order_path(@order)

    assert_select "button, input[type=submit]", text: /Batalkan pesanan/
  end

  test "pesanan yang bukti transfernya sedang diperiksa admin tidak bisa dibatalkan pelanggan" do
    @payment.update_columns(channel: Payment.channels[:manual], status: Payment.statuses[:submitted])

    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.pending?
  end

  test "pesanan yang sudah lunas tidak bisa dibatalkan pelanggan" do
    @payment.settle!

    patch cancel_order_path(@order)

    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.paid?
  end

  test "pesanan milik orang lain tidak ditemukan" do
    sign_out
    sign_in_as @lain

    patch cancel_order_path(@order)

    assert_response :not_found
    assert @order.reload.pending?
  end
end
