require "test_helper"

# Alur penuh tanpa mock internal: toko -> halaman gateway -> job callback -> penerima callback -> pesanan lunas.
# Satu-satunya yang diganti adalah "kabel HTTP" (FakeGateway.transport): isinya dikirim ke aplikasi
# ini sendiri lewat sesi tes, bukan lewat jaringan sungguhan.
class OnlinePaymentFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @transport_asli = FakeGateway.transport
    @pengiriman = []
    sign_in_as @user
  end

  teardown do
    FakeGateway.transport = @transport_asli
  end

  # Kabel palsu: melempar callback ke penerima. Balasan 2xx dari penerima = Net::HTTPOK,
  # selain itu = error, persis seperti yang dilihat gateway sungguhan.
  def sambungkan_ke_penerima(gagal_dulu: 0)
    FakeGateway.transport = lambda do |_url, body, headers|
      @pengiriman << body
      if @pengiriman.size <= gagal_dulu
        Net::HTTPServiceUnavailable.new("1.1", "503", "Service Unavailable")
      else
        post webhooks_payments_path, params: body, headers: headers
        response.successful? ? Net::HTTPOK.new("1.1", "200", "OK") : Net::HTTPInternalServerError.new("1.1", "500", "Error")
      end
    end
  end

  def bayar_di_gateway
    post order_online_payment_path(@order)
    follow_redirect!                       # halaman bayar milik gateway tiruan
    assert_select "button", text: /Bayar berhasil/
    patch request.path                     # pelanggan menekan tombol bayar di gateway
  end

  test "pelanggan membayar online: callback masuk dan pesanan menjadi paid" do
    sambungkan_ke_penerima

    bayar_di_gateway
    assert @order.reload.pending?, "sebelum callback sampai, pesanan belum lunas"

    perform_enqueued_jobs                  # gateway mengirim callback

    assert @order.reload.paid?
    assert @order.latest_payment.confirmed?
    assert_not_nil @order.latest_payment.paid_at

    get order_path(@order)
    assert_select "body", text: /Pembayaran sudah dikonfirmasi/
  end

  test "penerima sempat gagal: gateway mengirim ulang dan pesanan tetap lunas tepat sekali" do
    sambungkan_ke_penerima(gagal_dulu: 1)

    bayar_di_gateway
    perform_enqueued_jobs                  # percobaan 1: dibalas 503 -> job menjadwalkan ulang
    assert @order.reload.pending?

    perform_enqueued_jobs                  # percobaan 2: berhasil

    assert_equal 2, @pengiriman.size
    assert @order.reload.paid?
  end

  test "gateway mengirim callback yang sama lagi: tidak ada yang berubah" do
    sambungkan_ke_penerima
    bayar_di_gateway
    perform_enqueued_jobs
    waktu_lunas = @order.latest_payment.paid_at

    FakeGateway::DeliverWebhookJob.perform_later(FakeGateway::Charge.last.id, "payment.paid")
    perform_enqueued_jobs

    assert_equal 2, @pengiriman.size
    assert_equal waktu_lunas, @order.reload.latest_payment.paid_at
    assert @order.paid?
  end
end
