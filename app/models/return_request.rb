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
  # Syarat diambil dari Order#return_blocker; pemilik pesanan juga harus pelanggan yang mengajukan.
  validate :order_must_be_returnable, on: :create


  # requested -> approved
def approve(admin_note: nil, internal_note: nil)
  transisi(dari: %i[requested]) do
    sekarang = Time.current
    update!(status: :approved, approved_at: sekarang,
            ship_back_deadline: sekarang + Rails.configuration.x.returns.ship_back_days.days,
            admin_note: admin_note.to_s.strip.presence, internal_note: internal_note.to_s.strip.presence)
  end
end

# requested -> rejected; catatan untuk pelanggan wajib
def reject(admin_note:, internal_note: nil)
  catatan = admin_note.to_s.strip
  if catatan.blank?
    errors.add(:admin_note, "wajib diisi saat menolak")
    return false
  end

  transisi(dari: %i[requested]) do
    update!(status: :rejected, admin_note: catatan, internal_note: internal_note.to_s.strip.presence, resolved_at: Time.current)
  end
end

# requested / approved -> canceled
def cancel
  transisi(dari: %i[requested approved]) { update!(status: :canceled, resolved_at: Time.current) }
end

  private

  # Satu pintu untuk semua transisi: kunci baris, baca ulang statusnya, jalankan blok hanya bila sah.
  def transisi(dari:)
    sah = false
    with_lock do
      sah = dari.map(&:to_s).include?(status)
      yield if sah
    end
    errors.add(:base, "Permintaan ini sudah diproses.") unless sah
    sah
  end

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

  # validasi bahwa order harus bisa dikembalikan, misal statusnya harus paid, belum ada return request lain yang masih open, dan belum lewat batas waktu pengembalian barang
  def order_must_be_returnable
    return errors.add(:base, "Pesanan bukan milik pelanggan ini.") if order && order.user_id != user_id

    alasan = order&.return_blocker
    errors.add(:base, alasan) if alasan
  end
end