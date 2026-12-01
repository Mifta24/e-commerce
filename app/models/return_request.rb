class ReturnRequest < ApplicationRecord
  belongs_to :order
  belongs_to :user
  belongs_to :refund, optional: true
  has_many_attached :photos

  # konstanta alasan pengembalian barang, untuk memudahkan analisis data. "Lainnya" untuk alasan yang tidak tercakup di daftar ini.
  REASONS = [ "Barang rusak", "Tidak sesuai deskripsi", "Salah kirim", "Jumlah kurang", "Lainnya" ].freeze
  enum :status, { requested: 0, approved: 1, shipped_back: 2, accepted: 3, rejected: 4,
                  item_rejected: 5, expired: 6, canceled: 7, not_received: 8 }

  validates :reason, inclusion: { in: REASONS }
  validates :description, presence: true, if: -> { reason == "Lainnya" }
  validate :photos_must_be_valid

  private

  # validasi foto pengembalian barang: minimal 1, maksimal 3, format JPG/PNG/WebP, ukuran maksimal 5 MB per foto
  def photos_must_be_valid
    fotos = photos.attachments
    errors.add(:photos, "minimal 1 foto") if fotos.empty?
    errors.add(:photos, "maksimal 3 foto") if fotos.size > 3
    fotos.each do |foto|
      errors.add(:photos, "harus berformat JPG, PNG, atau WebP") unless %w[image/jpeg image/png image/webp].include?(foto.content_type)
      errors.add(:photos, "maksimal 5 MB per foto") if foto.byte_size > 5.megabytes
    end
  end
end