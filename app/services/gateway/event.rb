# A normalized callback event, whatever the provider's original format.
# type: payment.paid | payment.failed | payment.expired | refund.succeeded | refund.failed
module Gateway
  Event = Data.define(:event_id, :type, :payment_external_id, :refund_external_id, :amount, :occurred_at)
end
