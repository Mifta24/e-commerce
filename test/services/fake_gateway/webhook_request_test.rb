require "test_helper"

class FakeGateway::WebhookRequestTest < ActiveSupport::TestCase
  setup do
    @charge = FakeGateway::Charge.create!(amount: 25_000)
    @secret = Rails.configuration.x.gateway.webhook_secret
  end

  test "body berisi event dengan id deterministik dan data tagihan" do
    request = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.paid")
    body = JSON.parse(request.body)

    assert_equal "evt_#{@charge.external_id}_payment.paid", body["id"]
    assert_equal "payment.paid", body["type"]
    assert_equal @charge.external_id, body.dig("data", "charge_id")
    assert_equal 25_000, body.dig("data", "amount")
  end

  test "header bertanda tangan valid untuk body yang sama" do
    request = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.paid")

    assert_equal "application/json", request.headers["Content-Type"]
    assert FakeGateway::Signature.verify!(request.body, request.headers["X-Gateway-Signature"], secret: @secret)
  end

  test "dua build di waktu berbeda menghasilkan event id yang sama" do
    pertama = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.paid", now: Time.current)
    kedua   = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.paid", now: 2.minutes.from_now)

    assert_equal JSON.parse(pertama.body)["id"], JSON.parse(kedua.body)["id"]
  end
end
