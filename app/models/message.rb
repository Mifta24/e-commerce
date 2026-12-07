class Message < ApplicationRecord
  MAX_BODY = 1000
  # hanya dua jenis konteks yang boleh menempel pada pesan
  KONTEKS = %w[Product Order].freeze

  belongs_to :conversation
  belongs_to :user # pengirim
  belongs_to :context, polymorphic: true, optional: true
  # photo format must be like image/jpeg, image/png, atau image/webp
  PHOTO_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PHOTO = 5.megabytes

  # nomalize body allowed nil the nil convert to empty string
  normalizes :body, with: ->(teks) { teks.to_s.gsub("\r\n", "\n").strip }, apply_to_nil: true

  validates :body, length: { maximum: MAX_BODY, too_long: "maksimal %{count} karakter" }
  validate :body_or_photo_exist
  validate :photo_valid
  validate :pengirim_sah
  # konteks hanya diperiksa saat pesan dibuat: produk/pesanan boleh terhapus belakangan
  validate :konteks_sah, on: :create

  # validasi image: presence, size, dan content_type
  has_one_attached :photo do |attachable|
    attachable.variant :small, resize_to_limit: [ 320, 320 ]
  end

  # update last_message_at di percakapan, supaya urutan percakapan tetap benar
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

  def body_or_photo_exist
    if body.blank? && !photo.attached?
      errors.add(:base, "Pesan atau foto harus diisi")
    end
  end

  def photo_valid
    return unless photo.attached?

    if photo.byte_size > MAX_PHOTO
      errors.add(:photo, "maksimal 5 MB")                               # ukuran
    elsif !PHOTO_TYPES.include?(photo.content_type)
      errors.add(:photo, "harus berformat JPG, PNG, atau WebP")         # tipe
    end
  end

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
