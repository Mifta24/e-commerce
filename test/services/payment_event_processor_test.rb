require "test_helper"

class PaymentEventProcessorTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id)
  end

  def event(type: "payment.paid", payment_external_id: @charge.external_id, refund_external_id: nil, amount: 10_000)
    Gateway::Event.new(event_id: "evt_x", type: type, payment_external_id: payment_external_id,
                       refund_external_id: refund_external_id, amount: amount, occurred_at: Time.current)
  end

  test "a flagged payment is audited with the amount that was expected and the one that was received" do
    assert_equal :flagged, PaymentEventProcessor.call(event(amount: 10_001))

    log = AuditLog.where(action: "payment.flagged").sole
    assert_equal @payment, log.auditable
    assert_nil log.actor                          # the gateway sent it, no person did anything
    assert_equal 10_000, log.details["amount"]    # what the payment should have been
    assert_equal 10_001, log.details["received"]  # what the gateway reported
    assert_equal @order.id, log.details["order_id"]
    assert_equal "gateway", log.details["source"]
    assert_equal 0, AuditLog.where(action: "payment.settled").count
  end

  test "a flagged payment with no amount at all is audited too, with an empty received amount" do
    assert_equal :flagged, PaymentEventProcessor.call(event(amount: nil))

    log = AuditLog.where(action: "payment.flagged").sole
    assert log.details.key?("received"), "the entry must say that nothing was received"
    assert_nil log.details["received"]
  end

  test "a payment with the right amount is not flagged" do
    PaymentEventProcessor.call(event)

    assert_equal 0, AuditLog.where(action: "payment.flagged").count
  end

  test "payment.paid with a wrong or missing amount is flagged and settles nothing" do
    [ 1, 10_001, nil ].each do |amount|
      assert_equal :flagged, PaymentEventProcessor.call(event(amount: amount))
      assert @payment.reload.waiting?
      assert @order.reload.pending?
    end
  end

  test "a flagged amount mismatch reaches the admins, and a matching amount does not" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)

    assert_difference -> { admin.notifications.where(kind: "payment_amount_mismatch").count }, 1 do
      perform_enqueued_jobs { PaymentEventProcessor.call(event(amount: 1)) }
    end
    assert_empty @user.notifications.where(kind: "payment_amount_mismatch")

    assert_no_difference -> { Notification.where(kind: "payment_amount_mismatch").count } do
      perform_enqueued_jobs { PaymentEventProcessor.call(event(amount: 10_000)) }
    end
  end

  # Out-of-order delivery: the gateway may deliver events in any order. Instead of comparing timestamps,
  # the handlers are written so that the ORDER DOES NOT MATTER for the final state.
  test "paid, failed and expired in ANY order always end with a confirmed payment and a paid order" do
    types = %w[payment.paid payment.failed payment.expired]

    types.permutation.each do |order_of_arrival|
      @payment.update_columns(status: Payment.statuses[:waiting], paid_at: nil, failure_reason: nil)
      @order.update_columns(status: Order.statuses[:pending])

      order_of_arrival.each { |type| PaymentEventProcessor.call(event(type: type)) }

      assert @payment.reload.confirmed?, "payment not confirmed for arrival order #{order_of_arrival.inspect}"
      assert @order.reload.paid?, "order not paid for arrival order #{order_of_arrival.inspect}"
    end
  end

  test "payment.paid for a waiting payment and a pending order is applied" do
    assert_equal :applied, PaymentEventProcessor.call(event)

    assert @payment.reload.confirmed?
    assert_not_nil @payment.paid_at
    assert @order.reload.paid?
  end

  test "an unknown event type is ignored and changes nothing" do
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded"))

    assert @payment.reload.waiting?
    assert @order.reload.pending?
  end

  test "an unknown external_id is ignored" do
    assert_equal :ignored, PaymentEventProcessor.call(event(payment_external_id: "ch_unknown"))

    assert @order.reload.pending?
  end

  test "an already confirmed payment is ignored, not processed twice" do
    @payment.settle!
    paid_at = @payment.reload.paid_at

    assert_equal :ignored, PaymentEventProcessor.call(event)

    assert_equal paid_at, @payment.reload.paid_at
  end

  # ---- state machine (stage 2) ----

  test "payment.failed for a waiting payment marks it failed, and the order stays pending" do
    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.failed"))

    assert @payment.reload.failed?
    assert @payment.failure_reason.present?
    assert @order.reload.pending?
  end

  test "payment.expired for a waiting payment marks it expired, and the order stays pending" do
    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.expired"))

    assert @payment.reload.expired?
    assert @order.reload.pending?
  end

  test "payment.failed and payment.expired arriving after payment do not roll the status back" do
    @payment.settle!

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.failed"))
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.expired"))

    assert @payment.reload.confirmed?
    assert @order.reload.paid?
  end

  test "payment.failed twice: the second is ignored" do
    PaymentEventProcessor.call(event(type: "payment.failed"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.failed"))
  end

  test "a late payment.paid after failed still settles the order, because the money really came in" do
    PaymentEventProcessor.call(event(type: "payment.failed"))

    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.paid"))

    assert @payment.reload.confirmed?
    assert @order.reload.paid?
  end

  test "a late payment.paid after expired still settles the order" do
    PaymentEventProcessor.call(event(type: "payment.expired"))

    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.paid"))

    assert @order.reload.paid?
  end

  # ---- incoming money that does not pay for an order (stage 5) ----

  test "payment.paid for an already canceled order is recorded as confirmed and refunded automatically" do
    @order.cancel

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      assert_equal :applied, PaymentEventProcessor.call(event)
    end

    assert @payment.reload.confirmed?
    assert_not_nil @payment.paid_at
    assert @order.reload.canceled?, "the order is not revived"
    refund = @payment.refunds.last
    assert refund.requested?
    assert_equal 10_000, refund.amount
  end

  test "money that arrives after the order was canceled is audited as a late payment, then as a refund request" do
    @order.cancel

    PaymentEventProcessor.call(event)

    late = AuditLog.where(action: "payment.received_late").sole
    assert_equal @payment, late.auditable
    assert_nil late.actor                          # the gateway did it, not a person
    assert_equal "gateway", late.details["source"]
    assert_equal 10_000, late.details["amount"]
    assert_equal @order.id, late.details["order_id"]
    assert_equal 1, AuditLog.where(action: "refund.requested").count
    assert_equal 0, AuditLog.where(action: "payment.settled").count, "an order that was not revived is not 'settled'"
  end

  test "a normal payment is audited as settled, not as late" do
    PaymentEventProcessor.call(event)

    assert_equal 1, AuditLog.where(action: "payment.settled").count
    assert_equal 0, AuditLog.where(action: "payment.received_late").count
  end

  test "a repeated late payment event adds no second audit entry" do
    @order.cancel
    PaymentEventProcessor.call(event)

    assert_no_difference -> { AuditLog.where(action: "payment.received_late").count } do
      PaymentEventProcessor.call(event)
    end
  end

  test "a late payment is not recorded when its audit entry cannot be written" do
    @order.cancel
    status_before = @payment.reload.status
    original = AuditLog.method(:record!)
    # only the late-payment entry fails; the refund request that follows would write its own entry fine
    AuditLog.define_singleton_method(:record!) do |action, *args, **kwargs|
      raise ActiveRecord::RecordInvalid if action == "payment.received_late"

      original.call(action, *args, **kwargs)
    end

    assert_raises(ActiveRecord::RecordInvalid) { PaymentEventProcessor.call(event) }

    assert_equal status_before, @payment.reload.status, "no money recorded without a log"
    assert_nil @payment.paid_at
    assert_equal 0, @payment.refunds.count
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  test "a repeated payment.paid for an already confirmed payment creates no refund" do
    @order.cancel
    PaymentEventProcessor.call(event)

    assert_no_difference -> { Refund.count } do
      assert_equal :ignored, PaymentEventProcessor.call(event)
    end
  end

  test "payment.paid for an unknown charge creates no refund" do
    assert_equal :ignored, PaymentEventProcessor.call(event(payment_external_id: "ch_unknown"))
    assert_equal 0, Refund.count
  end

  # ---- refund results from the gateway ----

  def refund_requested
    @order.cancel
    PaymentEventProcessor.call(event) # late incoming money -> automatic refund
    @refund = @payment.reload.refunds.last
    @refund.update!(external_id: "rf_abc")
    @refund
  end

  test "a gateway refund answer is written to the audit log as the system, once" do
    refund_requested

    assert_difference -> { AuditLog.where(action: "refund.succeeded").count }, 1 do
      PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))
      PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc")) # duplicate
    end

    log = AuditLog.where(action: "refund.succeeded").sole
    assert_nil log.actor
    assert_equal @refund, log.auditable
    assert_equal "gateway", log.details["source"]
  end

  test "a failed gateway refund is written to the audit log" do
    refund_requested

    assert_difference -> { AuditLog.where(action: "refund.failed").count }, 1 do
      PaymentEventProcessor.call(event(type: "refund.failed", refund_external_id: "rf_abc"))
    end
  end

  test "refund.succeeded turns a requested refund into succeeded" do
    refund_requested

    assert_equal :applied, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert @refund.reload.succeeded?
    assert_not_nil @refund.processed_at
  end

  test "refund.failed turns a requested refund into failed" do
    refund_requested

    assert_equal :applied, PaymentEventProcessor.call(event(type: "refund.failed", refund_external_id: "rf_abc"))

    assert @refund.reload.failed?
  end

  test "refund.failed arriving after succeeded does not roll the refund back" do
    refund_requested
    PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.failed", refund_external_id: "rf_abc"))

    assert @refund.reload.succeeded?
  end

  test "refund.succeeded twice: the second is ignored" do
    refund_requested
    PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))
  end

  test "a refund event for an unknown refund is ignored" do
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_unknown"))
  end
end
