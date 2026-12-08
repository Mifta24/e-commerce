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
    end
    # notifier
    Notifier.call(:payment_confirmed, self)
 end

  # Starts a payment through the gateway: record the intent first, then call the gateway
  def self.start_gateway_payment!(order:, return_url:, gateway: Gateway.current)
    # create a new payment with waiting status so the gateway webhook can update it later
    payment = order.payments.create!(
      channel: :gateway,
      status: :waiting,
      amount: order.total,
    )

    begin
      charge = gateway.create_charge(payment, return_url: return_url)
      payment.update!(external_id: charge.external_id, pay_url: charge.pay_url)
    rescue StandardError => e
      # technical details only go to the log; the customer only sees a generic message
      Rails.logger.error("[gateway] failed to create charge for payment #{payment.id}: #{e.class}: #{e.message}")
        payment.reload.update!(status: :failed, failure_reason: "Gagal membuat tagihan di gateway")
      raise Gateway::Error, "Gagal membuat tagihan di gateway"
    end

    payment
  end

  # admin confirms the payment, so the order becomes paid
  def confirm!
    transaction do
      update!(status: :confirmed, reviewed_at: Time.current)
      order.update!(status: :paid)
    end
    # notifier
    Notifier.call(:payment_confirmed, self)
  end

  # admin rejects the payment
  def reject!(reason)
    transaction do
      update!(status: :rejected, note: reason, reviewed_at: Time.current)
    end
    # notifier
    Notifier.call(:payment_rejected, self)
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
