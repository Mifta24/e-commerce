require "test_helper"

class Gateway::FakeTest < ActiveSupport::TestCase
  setup do
    @gateway = Gateway::Fake.new
    @secret  = Rails.configuration.x.gateway.webhook_secret
  end

  def tagihan
    @tagihan ||= FakeGateway::Charge.create!(amount: 10_000)
  end

  def kirim(body, header: FakeGateway::Signature.sign(body, secret: @secret))
    @gateway.parse_webhook(body, { "X-Gateway-Signature" => header })
  end

  test "create_charge membuat tagihan tiruan dan mengembalikan id serta url bayar" do
    hasil = @gateway.create_charge(Payment.new(amount: 10_000), return_url: "http://www.example.com/orders/1")

    assert_instance_of Gateway::Charge, hasil
    assert_equal "/fake_gateway/charges/#{hasil.external_id}", hasil.pay_url

    charge = FakeGateway::Charge.find_by!(external_id: hasil.external_id)
    assert charge.unpaid?
    assert_equal 10_000, charge.amount
    assert_equal "http://www.example.com/orders/1", charge.return_url
  end

  test "parse_webhook mengubah callback valid menjadi event internal" do
    request = FakeGateway::WebhookRequest.build(charge: tagihan, type: "payment.paid")

    event = @gateway.parse_webhook(request.body, request.headers)

    assert_instance_of Gateway::Event, event
    assert_equal "payment.paid", event.type
    assert_equal tagihan.external_id, event.payment_external_id
    assert_equal "evt_#{tagihan.external_id}_payment.paid", event.event_id
    assert_nil event.refund_external_id
    assert_kind_of Time, event.occurred_at
  end

  test "parse_webhook menolak body yang diubah" do
    request = FakeGateway::WebhookRequest.build(charge: tagihan, type: "payment.paid")

    assert_raises(Gateway::InvalidSignature) do
      @gateway.parse_webhook(request.body.sub("payment.paid", "payment.paod"), request.headers)
    end
  end

  test "parse_webhook menolak callback tanpa header tanda tangan" do
    request = FakeGateway::WebhookRequest.build(charge: tagihan, type: "payment.paid")

    assert_raises(Gateway::InvalidSignature) { @gateway.parse_webhook(request.body, {}) }
  end

  test "parse_webhook menolak body bukan JSON walau tanda tangannya benar" do
    assert_raises(Gateway::InvalidPayload) { kirim("bukan json") }
  end

  test "parse_webhook menolak JSON yang tidak punya data.charge_id" do
    assert_raises(Gateway::InvalidPayload) { kirim({ id: "evt_1", type: "payment.paid", data: {} }.to_json) }
    assert_raises(Gateway::InvalidPayload) { kirim([ 1, 2 ].to_json) }
  end

  test "cancel_charge membatalkan tagihan yang belum dibayar" do
    hasil = @gateway.create_charge(Payment.new(amount: 10_000), return_url: "http://www.example.com/orders/1")
    payment = Payment.new(external_id: hasil.external_id)

    @gateway.cancel_charge(payment)

    assert FakeGateway::Charge.find_by!(external_id: hasil.external_id).canceled?
  end

  test "cancel_charge pada tagihan yang sudah dibayar tidak mengubahnya dan tidak error" do
    tagihan.pay!

    assert_nothing_raised { @gateway.cancel_charge(Payment.new(external_id: tagihan.external_id)) }

    assert tagihan.reload.paid?
  end

  test "cancel_charge untuk tagihan yang tidak dikenal tidak error" do
    assert_nothing_raised { @gateway.cancel_charge(Payment.new(external_id: "ch_tidakada")) }
  end
end
