class PaymentEventProcessor
  # Payment statuses that may be settled: not yet completed, or previously considered failed.
  SETTLEABLE_STATUSES = %w[waiting failed expired canceled].freeze

  def self.call(event)
    case event.type
    when "payment.paid"    then settle(event)
    when "payment.failed"  then close_payment(event, :failed, "Ditolak oleh gateway")
    when "payment.expired" then close_payment(event, :expired, "Tagihan kedaluwarsa")
    when "refund.succeeded" then settle_refund(event, :succeeded)
    when "refund.failed"    then settle_refund(event, :failed)
    else :ignored
    end
  end

  def self.settle(event)
    payment = Payment.find_by(external_id: event.payment_external_id)
    return :ignored unless payment

      payment.order.with_lock do
        payment.reload

        if !SETTLEABLE_STATUSES.include?(payment.status)
          :ignored
        elsif event.amount != payment.amount
          Rails.logger.error("[payment] Payment #{payment.id} amount mismatch: expected #{payment.amount}, got #{event.amount}")
          # fail closed: a missing amount (nil) is also a mismatch. Do not settle; an admin has to look at it.
          # The entry keeps what was reported (nil too), so the attempt stays on record after the notification is read.
          payment.audit!("payment.flagged", "received" => event.amount, "source" => "gateway")
          Notifier.call(:payment_amount_mismatch, payment)
          :flagged
        elsif payment.order.pending?
          payment.settle!
          :applied
        else
          # the money arrived, but the order was already canceled: record it, then refund
          payment.update!(status: :confirmed, paid_at: Time.current)
          payment.audit!("payment.received_late", "source" => "gateway") # same lock and transaction as the update
          refund = Refund.request!(payment: payment, reason: "Pembayaran diterima setelah pesanan dibatalkan")
          SubmitRefundJob.perform_later(refund.id)
          :applied
        end
      end
  end

  def self.close_payment(event, status, reason)
    payment = Payment.find_by(external_id: event.payment_external_id)
    return :ignored unless payment

    payment.order.with_lock do
      payment.reload
      if payment.waiting?
        payment.update!(status: status, failure_reason: reason)
        :applied
      else
        :ignored
      end
    end
  end

  def self.settle_refund(event, status)
    refund = Refund.find_by(external_id: event.refund_external_id)
    return :ignored unless refund

    refund.with_lock do
      if refund.requested?
        refund.update!(status: status, processed_at: Time.current)
        refund.audit!("refund.#{status}", "source" => "gateway")
        Notifier.call(:refund_succeeded, refund) if status == :succeeded
        :applied
      else
        :ignored
      end
    end
  end

  private_class_method :settle, :close_payment, :settle_refund
end
