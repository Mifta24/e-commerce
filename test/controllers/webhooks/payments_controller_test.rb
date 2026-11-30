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

  test "callback untuk pesanan yang sudah dibatalkan dibalas 200 dan pesanan tetap canceled" do
    @order.update!(status: :canceled)

    kirim callback

    assert_response :ok
    assert @order.reload.canceled?
    assert @payment.reload.waiting?
  end
end
