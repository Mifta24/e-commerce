require "test_helper"

class WebhooksPaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id)
    @secret  = Rails.configuration.x.gateway.webhook_secret
  end

  def callback(type: "payment.paid", now: Time.current, charge: @charge)
    FakeGateway::WebhookRequest.build(charge: charge, type: type, now: now)
  end

  def kirim(request, body: request.body, headers: request.headers)
    post webhooks_payments_path, params: body, headers: headers
  end

  def pesanan_tidak_berubah
    assert @order.reload.pending?
    assert @payment.reload.waiting?
  end

  test "callback valid melunasi pesanan" do
    kirim callback

    assert_response :ok
    assert @order.reload.paid?
    assert @payment.reload.confirmed?
  end

  test "callback yang sama dikirim dua kali: keduanya 200, pesanan lunas tepat sekali" do
    request = callback

    kirim request
    waktu_lunas = @payment.reload.paid_at
    kirim request

    assert_response :ok
    assert @order.reload.paid?
    assert_equal waktu_lunas, @payment.reload.paid_at
  end

  test "callback tanpa tanda tangan ditolak 401" do
    request = callback

    kirim request, headers: request.headers.except("X-Gateway-Signature")

    assert_response :unauthorized
    pesanan_tidak_berubah
  end

  test "callback dengan satu karakter body diubah ditolak 401" do
    request = callback

    kirim request, body: request.body.sub("payment.paid", "payment.paod")

    assert_response :unauthorized
    pesanan_tidak_berubah
  end

  test "callback dengan timestamp basi (10 menit lalu) ditolak 401" do
    kirim callback(now: 10.minutes.ago)

    assert_response :unauthorized
    pesanan_tidak_berubah
  end

  test "callback valid untuk tagihan yang tidak dikenal dibalas 200 tanpa mengubah apa pun" do
    kirim callback(charge: FakeGateway::Charge.create!(amount: 5_000))

    assert_response :ok
    pesanan_tidak_berubah
  end

  test "body bukan JSON walau tanda tangannya benar dibalas 400" do
    body = "bukan json"
    header = FakeGateway::Signature.sign(body, secret: @secret)

    kirim nil, body: body, headers: { "Content-Type" => "application/json", "X-Gateway-Signature" => header }

    assert_response :bad_request
    pesanan_tidak_berubah
  end

  # ---- pencatatan dan idempotensi (tahap 2) ----

  test "callback yang diterapkan dicatat di webhook_events" do
    request = callback

    assert_difference -> { WebhookEvent.count }, 1 do
      kirim request
    end

    catatan = WebhookEvent.last
    assert_equal "fake", catatan.provider
    assert_equal "evt_#{@charge.external_id}_payment.paid", catatan.event_id
    assert_equal "payment.paid", catatan.event_type
    assert_equal @charge.external_id, catatan.payment_external_id
    assert_equal request.body, catatan.payload
    assert catatan.applied?
    assert_not_nil catatan.processed_at
  end

  test "callback yang sama dua kali hanya dicatat sekali" do
    request = callback

    kirim request
    assert_no_difference -> { WebhookEvent.count } do
      kirim request
    end

    assert_response :ok
    assert @order.reload.paid?
  end

  test "callback untuk tagihan tidak dikenal dicatat dengan hasil ignored" do
    kirim callback(charge: FakeGateway::Charge.create!(amount: 5_000))

    assert_response :ok
    assert WebhookEvent.last.ignored?
  end

  test "callback yang ditolak tanda tangannya tidak dicatat sama sekali" do
    request = callback

    assert_no_difference -> { WebhookEvent.count } do
      kirim request, body: request.body.sub("payment.paid", "payment.paod")
    end
  end

  test "bila pemrosesan gagal di tengah, catatan dibatalkan sehingga kiriman ulang gateway bisa diproses" do
    request = callback
    @order.update_columns(recipient_name: "") # membuat order.update! di settle! gagal validasi

    kirim request

    assert_not_equal 200, response.status
    assert_equal 0, WebhookEvent.count
    pesanan_tidak_berubah

    @order.update_columns(recipient_name: "Budi") # masalah selesai; gateway mengirim ulang
    kirim request

    assert_response :ok
    assert @order.reload.paid?
    assert_equal 1, WebhookEvent.count
    assert WebhookEvent.last.applied?
  end

  test "callback tidak berurutan: failed setelah paid dicatat tapi tidak memundurkan pesanan" do
    kirim callback(type: "payment.paid")
    kirim callback(type: "payment.failed")

    assert_response :ok
    assert @order.reload.paid?
    assert @payment.reload.confirmed?
    assert_equal %w[applied ignored], WebhookEvent.order(:id).map(&:outcome)
  end

  test "callback paid untuk pesanan yang sudah dibatalkan dibalas 200, pesanan tetap canceled, dan uang direfund" do
    @order.cancel

    kirim callback

    assert_response :ok
    assert @order.reload.canceled?
    assert @payment.reload.confirmed?
    assert @payment.refunds.last.requested?
  end
end
