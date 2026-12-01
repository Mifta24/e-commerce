class PaymentEventProcessor
  # Status pembayaran yang boleh dilunasi: belum selesai atau tadinya dianggap gagal.
  BISA_DILUNASI = %w[waiting failed expired canceled].freeze

  def self.call(event)
    case event.type
    when "payment.paid"    then settle(event)
    when "payment.failed"  then tutup(event, :failed, "Ditolak oleh gateway")
    when "payment.expired" then tutup(event, :expired, "Tagihan kedaluwarsa")
    else :ignored
    end
  end

  def self.settle(event)
    payment = Payment.find_by(external_id: event.payment_external_id)
    return :ignored unless payment

    payment.order.with_lock do
      payment.reload
      if BISA_DILUNASI.include?(payment.status) && payment.order.pending?
        payment.settle!
        :applied
      else
        :ignored
      end
    end
  end

  def self.tutup(event, status, alasan)
    payment = Payment.find_by(external_id: event.payment_external_id)
    return :ignored unless payment

    payment.order.with_lock do
      payment.reload
      if payment.waiting?
        payment.update!(status: status, failure_reason: alasan)
        :applied
      else
        :ignored
      end
    end
  end

  private_class_method :settle, :tutup
end