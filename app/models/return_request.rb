class ReturnRequest < ApplicationRecord
  belongs_to :order
  belongs_to :user
  belongs_to :refund, optional: true
  has_many_attached :photos

  # konstanta alasan pengembalian barang, untuk memudahkan analisis data. "Lainnya" untuk alasan yang tidak tercakup di daftar ini.
  REASONS = [ "Barang rusak", "Tidak sesuai deskripsi", "Salah kirim", "Jumlah kurang", "Lainnya" ].freeze
  enum :status, { requested: 0, approved: 1, shipped_back: 2, accepted: 3, rejected: 4,
                  item_rejected: 5, expired: 6, canceled: 7, not_received: 8 }

  # Scope untuk mengambil semua permintaan retur yang bisa kedaluwarsa
  scope :expirable, -> { approved.where(ship_back_deadline: ...Time.current) }

  # dua status yang menunggu keputusan admin
  scope :menunggu_admin, -> { where(status: %i[requested shipped_back]) }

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

  # approved -> shipped_back
  def ship_back(courier:, tracking_number:)
    resi = tracking_number.to_s.strip
    errors.add(:return_courier, "tidak valid") unless Order::COURIERS.include?(courier)
    errors.add(:return_tracking_number, "wajib diisi") if resi.blank?
    return false if errors.any?

    transisi(dari: %i[approved]) do
      if ship_back_deadline < Time.current
        errors.add(:base, "Batas pengiriman barang sudah lewat.")
        next false
      end

      update!(status: :shipped_back, shipped_back_at: Time.current, return_courier: courier, return_tracking_number: resi)
      end
  end


  # shipped_back -> accepted: stok bertambah sekali dan refund dibuat dalam satu transaksi
  def accept(admin_note:, internal_note: nil)
    return false unless catatan_pemeriksaan?(admin_note)

    refund = nil
    hasil = transisi(dari: %i[shipped_back]) do
      pembayaran = order.payments.confirmed.order(:id).last
      unless pembayaran
        errors.add(:base, "Pesanan ini tidak punya pembayaran yang lunas.")
        next false
      end

      order.with_lock do
        order.order_items.includes(:product).order(:product_id).each do |item|
          produk = item.product
          produk.lock!
          produk.update!(stock: produk.stock + item.quantity)
        end

        refund = Refund.request!(payment: pembayaran, reason: "Retur disetujui")
        sekarang = Time.current
        update!(status: :accepted, refund: refund, received_at: sekarang, resolved_at: sekarang,
                admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
      end
    end

    SubmitRefundJob.perform_later(refund.id) if hasil && refund.payment.gateway?
    hasil
  end

  # shipped_back -> item_rejected: barang tiba tapi tidak layak
  def reject_item(admin_note:, internal_note: nil)
    return false unless catatan_pemeriksaan?(admin_note)

    transisi(dari: %i[shipped_back]) do
      sekarang = Time.current
      update!(status: :item_rejected, received_at: sekarang, resolved_at: sekarang,
              admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
    end
  end

  # shipped_back -> not_received: barang tidak pernah tiba
  def mark_not_received(admin_note:, internal_note: nil)
    return false unless catatan_pemeriksaan?(admin_note)

    transisi(dari: %i[shipped_back]) do
      update!(status: :not_received, resolved_at: Time.current,
              admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
    end
  end

  # approved -> expired: barang tidak dikirim balik sampai batas waktu
  def expire
    transisi(dari: %i[approved]) do
      unless ship_back_deadline < Time.current
        errors.add(:base, "Batas kirim balik belum lewat.")
        next false
      end

      update!(status: :expired, resolved_at: Time.current)
    end
  end

  private

  # validasi bahwa catatan pemeriksaan wajib diisi untuk keputusan pemeriksaan (accept, reject_item, not_received)
  def catatan_pemeriksaan?(admin_note)
    return true if admin_note.to_s.strip.present?

    errors.add(:admin_note, "wajib diisi untuk keputusan pemeriksaan")
    false
  end

  # transisi untuk dipakai `transisi` method: kunci baris, baca ulang statusnya, jalankan blok hanya bila sah.
  # Satu pintu untuk semua transisi: kunci baris, baca ulang statusnya, jalankan blok hanya bila sah.
  def transisi(dari:)
    sah = false
    hasil = true
    with_lock do
      sah = dari.map(&:to_s).include?(status)
      hasil = yield if sah
    end
    errors.add(:base, "Permintaan ini sudah diproses.") unless sah
    sah && hasil != false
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