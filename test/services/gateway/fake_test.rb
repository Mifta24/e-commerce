require "test_helper"

class Gateway::FakeTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @gateway = Gateway::Fake.new
    @secret  = Rails.configuration.x.gateway.webhook_secret
  end

  def charge
    @charge ||= FakeGateway::Charge.create!(amount: 10_000)
  end

  def post_webhook(body, header: FakeGateway::Signature.sign(body, secret: @secret))
    @gateway.parse_webhook(body, { "X-Gateway-Signature" => header })
  end

  test "create_charge creates a fake charge and returns the id and pay url" do
    result = @gateway.create_charge(Payment.new(amount: 10_000), return_url: "http://www.example.com/orders/1")

    assert_instance_of Gateway::Charge, result
    assert_equal "/fake_gateway/charges/#{result.external_id}", result.pay_url

    charge = FakeGateway::Charge.find_by!(external_id: result.external_id)
    assert charge.unpaid?
    assert_equal 10_000, charge.amount
    assert_equal "http://www.example.com/orders/1", charge.return_url
  end

  test "parse_webhook turns a valid callback into an internal event" do
    request = FakeGateway::WebhookRequest.build(charge: charge, type: "payment.paid")

    event = @gateway.parse_webhook(request.body, request.headers)

    assert_instance_of Gateway::Event, event
    assert_equal "payment.paid", event.type
    assert_equal charge.external_id, event.payment_external_id
    assert_equal "evt_#{charge.external_id}_payment.paid", event.event_id
    assert_nil event.refund_external_id
    assert_kind_of Time, event.occurred_at
  end

  test "parse_webhook rejects a tampered body" do
    request = FakeGateway::WebhookRequest.build(charge: charge, type: "payment.paid")

    assert_raises(Gateway::InvalidSignature) do
      @gateway.parse_webhook(request.body.sub("payment.paid", "payment.paod"), request.headers)
    end
  end

  test "parse_webhook rejects a callback without a signature header" do
    request = FakeGateway::WebhookRequest.build(charge: charge, type: "payment.paid")

    assert_raises(Gateway::InvalidSignature) { @gateway.parse_webhook(request.body, {}) }
  end

  test "parse_webhook rejects a non-JSON body even with a correct signature" do
    assert_raises(Gateway::InvalidPayload) { post_webhook("not json") }
  end

  test "parse_webhook rejects JSON without data.charge_id" do
    assert_raises(Gateway::InvalidPayload) { post_webhook({ id: "evt_1", type: "payment.paid", data: {} }.to_json) }
    assert_raises(Gateway::InvalidPayload) { post_webhook([ 1, 2 ].to_json) }
  end

  test "cancel_charge cancels an unpaid charge" do
    result = @gateway.create_charge(Payment.new(amount: 10_000), return_url: "http://www.example.com/orders/1")
    payment = Payment.new(external_id: result.external_id)

    @gateway.cancel_charge(payment)

    assert FakeGateway::Charge.find_by!(external_id: result.external_id).canceled?
  end

  test "cancel_charge on a paid charge leaves it unchanged and does not raise" do
    charge.pay!

    assert_nothing_raised { @gateway.cancel_charge(Payment.new(external_id: charge.external_id)) }

    assert charge.reload.paid?
  end

  test "cancel_charge for an unknown charge does not raise" do
    assert_nothing_raised { @gateway.cancel_charge(Payment.new(external_id: "ch_unknown")) }
  end

  test "refund requests a refund.succeeded callback for a paid charge" do
    charge.pay!
    payment = Payment.new(external_id: charge.external_id, amount: 10_000)
    refund  = Refund.new(payment: payment, amount: 10_000, external_id: "rf_abc")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ charge.id, "refund.succeeded", "rf_abc" ]) do
      @gateway.refund(refund)
    end
  end

  test "refund requests a refund.failed callback when the charge is set to fail refunds" do
    charge.pay!
    charge.update!(fail_refunds: true)
    payment = Payment.new(external_id: charge.external_id, amount: 10_000)
    refund  = Refund.new(payment: payment, amount: 10_000, external_id: "rf_abc")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ charge.id, "refund.failed", "rf_abc" ]) do
      @gateway.refund(refund)
    end
  end

  test "refund for an unpaid charge is rejected with Gateway::Error" do
    payment = Payment.new(external_id: charge.external_id, amount: 10_000)
    refund  = Refund.new(payment: payment, amount: 10_000, external_id: "rf_abc")

    assert_raises(Gateway::Error) { @gateway.refund(refund) }
  end

  test "parse_webhook carries refund_external_id for refund events" do
    request = FakeGateway::WebhookRequest.build(charge: charge, type: "refund.succeeded", refund_external_id: "rf_abc")

    event = @gateway.parse_webhook(request.body, request.headers)

    assert_equal "refund.succeeded", event.type
    assert_equal "rf_abc", event.refund_external_id
    assert_equal charge.external_id, event.payment_external_id
    assert_equal "evt_rf_abc_refund.succeeded", event.event_id
  end
end
