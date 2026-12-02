# Event callback yang sudah dinormalisasi, apa pun format asli penyedianya.
# type: payment.paid | payment.failed | payment.expired | refund.succeeded | refund.failed
module Gateway
  Event = Data.define(:event_id, :type, :payment_external_id, :refund_external_id, :occurred_at)
end
