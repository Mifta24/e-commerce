require "test_helper"

class WebhooksPaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id)
    @secret  = Rails.configuration.x.gateway.webhook_secret
  end

  def callback(type: "payment.paid", now: Time.current, charge: @charge)
    FakeGateway::WebhookRequest.build(charge: charge, type: type, now: now)
  end

  def deliver(request, body: request.body, headers: request.headers)
    post webhooks_payments_path, params: body, headers: headers
  end

  def assert_order_unchanged
    assert @order.reload.pending?
    assert @payment.reload.waiting?
  end

  test "valid callback settles the order" do
    deliver callback

    assert_response :ok
    assert @order.reload.paid?
    assert @payment.reload.confirmed?
  end

  test "the same callback sent twice: both return 200, the order is settled exactly once" do
    request = callback

    deliver request
    settled_at = @payment.reload.paid_at
    deliver request

    assert_response :ok
    assert @order.reload.paid?
    assert_equal settled_at, @payment.reload.paid_at
  end

  test "paid callback whose amount differs from the payment is NOT settled" do
    underpaid = FakeGateway::Charge.create!(amount: 1)
    @payment.update!(external_id: underpaid.external_id)

    deliver callback(charge: underpaid)

    assert_response :ok # the signature is valid, so we acknowledge it; retrying would not help
    assert_order_unchanged
    assert_equal "flagged", WebhookEvent.last.outcome
  end

  test "a flood of callbacks is answered with 429 and changes nothing" do
    # the test cache stores nothing; simulate a count that is already over the limit
    Webhooks::PaymentsController.cache_store.define_singleton_method(:increment) { |*, **| 61 }

    assert_no_difference "WebhookEvent.count" do
      deliver callback
    end

    assert_response :too_many_requests
    assert_order_unchanged
  ensure
    Webhooks::PaymentsController.cache_store.singleton_class.remove_method(:increment)
  end

  test "callback without a signature is rejected with 401" do
    request = callback

    deliver request, headers: request.headers.except("X-Gateway-Signature")

    assert_response :unauthorized
    assert_order_unchanged
  end

  test "callback with a single body character changed is rejected with 401" do
    request = callback

    deliver request, body: request.body.sub("payment.paid", "payment.paod")

    assert_response :unauthorized
    assert_order_unchanged
  end

  test "callback with a stale timestamp (10 minutes ago) is rejected with 401" do
    deliver callback(now: 10.minutes.ago)

    assert_response :unauthorized
    assert_order_unchanged
  end

  test "valid callback for an unknown charge is answered with 200 and changes nothing" do
    deliver callback(charge: FakeGateway::Charge.create!(amount: 5_000))

    assert_response :ok
    assert_order_unchanged
  end

  test "non-JSON body is answered with 400 even if the signature is correct" do
    body = "not json"
    header = FakeGateway::Signature.sign(body, secret: @secret)

    deliver nil, body: body, headers: { "Content-Type" => "application/json", "X-Gateway-Signature" => header }

    assert_response :bad_request
    assert_order_unchanged
  end

  # ---- recording and idempotency (stage 2) ----

  test "applied callback is recorded in webhook_events" do
    request = callback

    assert_difference -> { WebhookEvent.count }, 1 do
      deliver request
    end

    event_record = WebhookEvent.last
    assert_equal "fake", event_record.provider
    assert_equal "evt_#{@charge.external_id}_payment.paid", event_record.event_id
    assert_equal "payment.paid", event_record.event_type
    assert_equal @charge.external_id, event_record.payment_external_id
    assert_equal request.body, event_record.payload
    assert event_record.applied?
    assert_not_nil event_record.processed_at
  end

  test "the same callback twice is recorded only once" do
    request = callback

    deliver request
    assert_no_difference -> { WebhookEvent.count } do
      deliver request
    end

    assert_response :ok
    assert @order.reload.paid?
  end

  test "callback for an unknown charge is recorded with outcome ignored" do
    deliver callback(charge: FakeGateway::Charge.create!(amount: 5_000))

    assert_response :ok
    assert WebhookEvent.last.ignored?
  end

  test "callback rejected for its signature is not recorded at all" do
    request = callback

    assert_no_difference -> { WebhookEvent.count } do
      deliver request, body: request.body.sub("payment.paid", "payment.paod")
    end
  end

  test "if processing fails midway, the record is rolled back so the gateway's resend can be processed" do
    request = callback
    @order.update_columns(recipient_name: "") # makes order.update! in settle! fail validation

    deliver request

    assert_not_equal 200, response.status
    assert_equal 0, WebhookEvent.count
    assert_order_unchanged

    @order.update_columns(recipient_name: "Budi") # problem fixed; the gateway resends
    deliver request

    assert_response :ok
    assert @order.reload.paid?
    assert_equal 1, WebhookEvent.count
    assert WebhookEvent.last.applied?
  end

  test "out-of-order callback: failed after paid is recorded but does not roll the order back" do
    deliver callback(type: "payment.paid")
    deliver callback(type: "payment.failed")

    assert_response :ok
    assert @order.reload.paid?
    assert @payment.reload.confirmed?
    assert_equal %w[applied ignored], WebhookEvent.order(:id).map(&:outcome)
  end

  test "repeated paid callbacks for a canceled order request only one refund" do
    @order.cancel
    request = callback

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      deliver request
    end

    assert_response :ok
    assert @order.reload.canceled?
    assert @payment.reload.confirmed?
    assert @payment.refunds.sole.requested?

    assert_no_difference ["WebhookEvent.count", "Refund.count"] do
      assert_no_enqueued_jobs(only: SubmitRefundJob) do
        deliver request
      end
    end

    assert_response :ok
    assert @order.reload.canceled?
  end
end
