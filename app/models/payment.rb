class Payment < ApplicationRecord
  belongs_to :order
  has_one_attached :proof
  has_many :refunds, dependent: :restrict_with_error
  

  enum :channel, { manual: 0, gateway: 1 }
  enum :status, { submitted: 0, confirmed: 1, rejected: 2, waiting: 3,  failed: 4, expired: 5, canceled: 6 }
  BANKS = [ "BCA", "BNI", "BRI", "Mandiri", "CIMB Niaga", "Permata", "Danamon", "Bank Jago", "Bank Syariah Indonesia", "Bank Muamalat", "Bank Mega", "Bank Panin", "Bank OCBC NISP", "Bank Maybank", "Bank Commonwealth", "Bank UOB Indonesia" ]

  validates :amount, numericality: { only_integer: true, greater_than: 0 }
  validates :sender_name, presence: true, if: :manual?
  # validasi bank pengirim harus salah satu dari BANKS, dan hanya berlaku saat create (bukan saat update)
  validates :sender_bank, presence: true, inclusion: { in: BANKS, message: "tidak valid" }, on: :create, if: :manual?
  validates :proof, presence: { message: "harus diunggah" }, if: :manual?
  validates :note, presence: { message: "harus diisi saat menolak" }, if: -> { rejected? }
  validate :proof_must_be_valid



 #   dipanggil saat gateway memastikan uang masuk: pembayaran confirmed, pesanan paid.
 def settle!
    transaction do
      update!(status: :confirmed,  paid_at: Time.current)
      order.update!(status: :paid)
    end
 end

  #  memeulai pembayaran lewat gateway: catat dulu niatnya baru call gateway
  def self.start_gateway_payment!(order:, return_url:, gateway: Gateway.current)
    # buat pembayran baru statusnya menunggu, biar bisa diupdate nanti oleh webhook gateway
    payment = order.payments.create!(
      channel: :gateway,
      status: :waiting,
      amount: order.total,
    )

    begin
      charge = gateway.create_charge(payment, return_url: return_url)
      payment.update!(external_id: charge.external_id, pay_url: charge.pay_url)
    rescue StandardError => e
      # detail teknis cukup di log; pelanggan hanya melihat pesan umum
      Rails.logger.error("[gateway] gagal membuat tagihan payment #{payment.id}: #{e.class}: #{e.message}")
        payment.reload.update!(status: :failed, failure_reason: "Gagal membuat tagihan di gateway")
      raise Gateway::Error, "Gagal membuat tagihan di gateway"
    end

    payment
  end

  # admin konfirmasi pemayaran pesanan jadi paid statusnya
  def confirm!
    transaction do
      update!(status: :confirmed, reviewed_at: Time.current)
      order.update!(status: :paid)
    end
  end

  # admin menolak pemayaran
  def reject!(reason)
    transaction do
      update!(status: :rejected, note: reason, reviewed_at: Time.current)
    end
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
