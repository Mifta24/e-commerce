class Message < ApplicationRecord
  MAX_BODY = 1000
  # hanya dua jenis konteks yang boleh menempel pada pesan
  KONTEKS = %w[Product Order].freeze

  belongs_to :conversation
  belongs_to :user # pengirim
  belongs_to :context, polymorphic: true, optional: true

  # browser mengirim baris baru sebagai \r\n; samakan dulu supaya dihitung satu karakter
  normalizes :body, with: ->(teks) { teks.gsub("\r\n", "\n").strip }

  validates :body,
  presence: { message: "tidak boleh kosong" },
  length: { maximum: MAX_BODY, too_long: "maksimal %{count} karakter" }
  validate :pengirim_sah
  # konteks hanya diperiksa saat pesan dibuat: produk/pesanan boleh terhapus belakangan
  validate :konteks_sah, on: :create

  after_create_commit :perbarui_percakapan
  # untuk ActionCable: broadcast ke channel percakapan, supaya semua peserta percakapan bisa menerima pesan baru secara real-time
  after_create_commit :siarkan

  # "admin" atau "customer": dipakai CSS untuk menentukan sisi gelembung
  def peran
    user.admin? ? "admin" : "customer"
  end

  # Mencari konteks dari id yang dikirim form. Selalu lewat id (bukan nama kelas) supaya
  # input pengguna tidak pernah menentukan kelas apa yang dimuat. Pesanan hanya dicari
  # di antara pesanan milik pembeli itu sendiri. Tidak ketemu -> nil (pesan tetap terkirim).
  def self.cari_konteks(user, product_id: nil, order_id: nil)
    if product_id.present?
      Product.find_by(id: product_id)
    elsif order_id.present?
      user.orders.find_by(id: order_id)
    end
  end

  private

  def pengirim_sah
    return if user.nil? || conversation.nil?

    unless user.admin? || user_id == conversation.user_id
      errors.add(:user, "bukan peserta percakapan ini")
    end
  end

  def konteks_sah
    return if context_type.blank?

    if KONTEKS.exclude?(context_type) || context.nil?
      errors.add(:context, "tidak valid")
    elsif user&.admin?
      errors.add(:context, "tidak boleh ada pada pesan admin")
    elsif context_type == "Order" && context.user_id != conversation&.user_id
      errors.add(:context, "bukan pesanan pembeli ini")
    end
  end

  def perbarui_percakapan
    conversation.update_column(:last_message_at, created_at)
  end

  def siarkan
    broadcast_append_to conversation
  rescue StandardError => e
    Rails.logger.error("Gagal menyiarkan pesan #{id}: #{e.message}")
  end
end
