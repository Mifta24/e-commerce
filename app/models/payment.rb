class Payment < ApplicationRecord
  belongs_to :order
  has_one_attached :proof
  has_many :refunds, dependent: :restrict_with_error


  enum :channel, { manual: 0, gateway: 1 }
  enum :status, { submitted: 0, confirmed: 1, rejected: 2, waiting: 3,  failed: 4, expired: 5, canceled: 6 }
  BANKS = [ "BCA", "BNI", "BRI", "Mandiri", "CIMB Niaga", "Permata", "Danamon", "Bank Jago", "Bank Syariah Indonesia", "Bank Muamalat", "Bank Mega", "Bank Panin", "Bank OCBC NISP", "Bank Maybank", "Bank Commonwealth", "Bank UOB Indonesia" ]

  validates :amount, numericality: { only_integer: true, greater_than: 0 }
  validates :sender_name, presence: true, if: :manual?
  # the sender bank must be one of BANKS; only enforced on create (not on update)
  validates :sender_bank, presence: true, inclusion: { in: BANKS, message: "tidak valid" }, on: :create, if: :manual?
  validates :proof, presence: { message: "harus diunggah" }, if: :manual?
  validates :note, presence: { message: "harus diisi saat menolak" }, if: -> { rejected? }
  validate :proof_must_be_valid



 # Called when the gateway confirms the money arrived: payment becomes confirmed, order becomes paid.
 def settle!
    transaction do
      update!(status: :confirmed,  paid_at: Time.current)
      order.update!(status: :paid)
      audit!("payment.settled", "source" => "gateway") # same transaction: no change without a log
    end
    # notifier
    Notifier.call(:payment_confirmed, self)
 end

  # Starts a payment through the gateway: record the intent first, then call the gateway
  def self.start_gateway_payment!(order:, return_url:, gateway: Gateway.current)
    # before calling the gateway check with lock
    payment = order.with_lock do
      unless order.awaiting_payment? && order.payment_deadline.future?
        raise Gateway::Error, "Pesanan ini tidak sedang menunggu pembayaran."
      end

      order.payments.create!(channel: :gateway, status: :waiting, amount: order.total)
    end
    begin
      charge = gateway.create_charge(payment, return_url: return_url)
      # the pay url is not trusted: it is later used for a redirect and printed as a link
      raise Gateway::Error, "pay url tidak aman" unless Gateway.safe_pay_url?(charge.pay_url)

      payable = order.with_lock do
        payment.reload
        active = order.pending? && payment.waiting?

        payment.update!(
          external_id: charge.external_id,
          pay_url: active ? charge.pay_url : nil
        )

        active
    end
    rescue => error
      Rails.logger.error("[gateway] create_charge failed for payment #{payment.id}: #{error.class}: #{error.message}")
      order.with_lock do
        payment.reload
        # Update payment status to failed if it is still waiting, and set the failure reason
        if payment.waiting?
          payment.update!(status: :failed, failure_reason: "Gagal membuat tagihan di gateway")
        end
      end
      raise Gateway::Error, "Gagal membuat tagihan di gateway"
    end

    unless payable
      if payment.canceled?
        begin
          gateway.cancel_charge(payment)
        rescue StandardError => error
          Rails.logger.error(
            "[gateway] Gagal membatalkan tagihan payment #{payment.id}: #{error.class}"
          )
        end
      end

      raise Gateway::Error, "Pesanan ini tidak sedang menunggu pembayaran."
    end

    payment
  end

  # admin confirms the payment, so the order becomes paid
  def confirm!
    payment_order = order

    confirmed = payment_order.with_lock do
      reload
      next false unless submitted? && payment_order.pending?

      update!(status: :confirmed, reviewed_at: Time.current)
      payment_order.update!(status: :paid)
      audit!("payment.confirmed")
      true
    end

    Notifier.call(:payment_confirmed, self) if confirmed
    confirmed
  end

  # admin rejects the payment
  def reject!(reason)
    payment_order = order

    rejected = payment_order.with_lock do
      reload
      next false unless submitted? && payment_order.pending?

      update!(status: :rejected, note: reason, reviewed_at: Time.current)
      payment_order.update!(status: :pending)
      audit!("payment.rejected", "reason" => reason)
      true
    end

    Notifier.call(:payment_rejected, self) if rejected
    rejected
  end

  # Writes one audit entry about this payment. The common facts are filled in here, so each call site
  # only adds what is specific to it. Must be called inside the transaction of the change it describes.
  # Public because PaymentEventProcessor records a late payment (same reason Refund#audit! is public).
  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "amount" => amount, "order_id" => order_id }.merge(extra))
  end

  private

  def proof_must_be_valid
    return unless proof.attached?

    unless %w[image/jpeg image/png image/webp].include?(proof.content_type)
      errors.add(:proof, "harus berformat JPG, PNG, atau WebP")
    end

    if proof.byte_size > 5.megabytes
      errors.add(:proof, "maksimal 5 MB")
    end
  end
end
