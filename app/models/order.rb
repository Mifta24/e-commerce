class Order < ApplicationRecord
  belongs_to :user
  has_many :order_items, dependent: :destroy
  has_many :payments, dependent: :destroy
  has_many :refunds, through: :payments
  has_many :return_requests, dependent: :restrict_with_error

  enum :status, { pending: 0, paid: 1, shipped: 2, completed: 3, canceled: 4 }
  # konstanta untuk daftar kurir yang tersedia. Konstanta ini digunakan untuk membatasi pilihan kurir yang dapat dipilih saat mengirimkan pesanan. Dengan mendefinisikan daftar kurir sebagai konstanta, kita dapat dengan mudah mengelola dan memperbarui daftar kurir yang tersedia di seluruh aplikasi.
  COURIERS = [ "JNE", "J&T Express", "SiCepat", "AnterAja", "Pos Indonesia", "Ninja Xpress" ].freeze

  # Pesanan yang uangnya sudah atau sedang dikembalikan. Refund failed belum mengeluarkan uang, jadi tidak ikut.
  REFUND_AKTIF = %w[requested succeeded].freeze
  # Status pesanan yang dianggap penjualan: sudah dibayar
  LAKU = %w[paid shipped completed].freeze
  scope :laku, -> { where(status: LAKU).where.not(id: Refund.where(status: REFUND_AKTIF).select(:order_id)) }

  # Pesanan dalam N hari terakhir, dihitung per tanggal kalender: hari ini + (N - 1) hari sebelumnya,
  # mulai pukul 00:00. Jadi periode 7 hari = tepat 7 batang di grafik.
  scope :dalam_hari, ->(hari) { where(created_at: (hari - 1).days.ago.beginning_of_day..Time.current) }

  # Pesanan yang bukti bayarnya sudah dikirim pelanggan dan belum diperiksa admin
  scope :menunggu_verifikasi, -> { pending.where(id: Payment.submitted.select(:order_id)) }

  # Batas tanggal untuk filter admin. Tanggal kosong (nil) berarti tidak dibatasi.
  scope :dari_tanggal, ->(tanggal) { tanggal ? where(created_at: tanggal.beginning_of_day..) : all }
  scope :sampai_tanggal, ->(tanggal) { tanggal ? where(created_at: ..tanggal.end_of_day) : all }

  # shipped yang dikirim lebih dari auto_complete_days hari lalu; diselesaikan otomatis oleh job
  scope :auto_completable, -> { shipped.where(shipped_at: ...Rails.configuration.x.returns.auto_complete_days.days.ago) }

  # Cari berdasarkan nomor pesanan (boleh diawali #), nama atau email pelanggan, atau nama penerima.
  def self.search(keyword)
    keyword = keyword.to_s.strip
    return all if keyword.blank?

    pola = "%#{sanitize_sql_like(keyword)}%"
    syarat = "users.name ILIKE :q OR users.email_address ILIKE :q OR orders.recipient_name ILIKE :q"
    # nomor hanya dicocokkan kalau isinya angka (maksimal 9 digit supaya tidak melebihi batas integer)
    nomor = keyword.delete_prefix("#") # hapus tanda # kalau ada
    syarat += " OR orders.id = :id" if nomor.match?(/\A\d{1,9}\z/)

    joins(:user).where(syarat, q: pola, id: nomor.to_i)
  end


  # Penjualan per hari untuk grafik: array berisi satu hash per tanggal, dari yang terlama ke hari ini.
  # Tanggal tanpa penjualan tetap ada (total 0) supaya grafiknya tidak bolong.
  def self.penjualan_per_hari(hari)
    # pluck di[pake buat ambil data created_at dari pesanan yg laku dan setalh itu di group by tanggalnya, sehingga kita bisa menghitung total penjualan dan jumlah pesanan per tanggal.]
    # pluck mengembalikan waktu dalam zona Jakarta, jadi to_date sudah sesuai tanggal di Indonesia
    per_tanggal = laku.dalam_hari(hari).pluck(:created_at, :total).group_by { |waktu, _total| waktu.to_date }

    # buat array dari tanggal-tanggal yang diinginkan, dari yang terlama ke hari ini. Untuk setiap tanggal, ambil total penjualan dan jumlah pesanan dari per_tanggal. Jika tidak ada penjualan pada tanggal itu, total = 0 dan jumlah = 0.
    (hari - 1).downto(0).map do |mundur|
      tanggal = Date.current - mundur # tanggal sekarang dikurangi mundur hari, sehingga mundur = 0 = hari ini, mundur = 1 = kemarin, dst.
      baris = per_tanggal.fetch(tanggal, [])
      { tanggal: tanggal, total: baris.sum { |_waktu, total| total }, jumlah: baris.size }
    end
  end

  # Pesanan yang belum dibayar dan sudah lewat batas waktu.
  # Pesanan yang bukti bayarnya sedang menunggu verifikasi admin tidak ikut.
  scope :expired_unpaid, -> {
    pending
      .where(created_at: ...Rails.configuration.x.payment.deadline_hours.hours.ago)
      .where.not(id: Payment.submitted.select(:order_id))
  }

  validates :recipient_name, :phone, :street, :city, :province, :postal_code, presence: true
  validates :invoice_number, uniqueness: true, allow_nil: true

  # Nomor invoice diberikan sekali, saat pesanan pertama kali berstatus paid, lewat jalur mana pun
  # (konfirmasi admin, webhook gateway, dst). Setelah itu tidak berubah lagi, termasuk bila pesanan dibatalkan.
  # after_save, bukan before_save: nomornya memakai id, yang baru ada setelah pesanan baru pertama kali disimpan.
  after_save :assign_invoice_number, if: -> { paid? && invoice_number.blank? }
  # hanya diperiksa saat admin menandai pesanan dikirim (save dengan context: :ship)
  validate :shipping_info_present, on: :ship


  def self.checkout(user:, cart:, address:)
   order= user.orders.build(
    recipient_name: address.recipient_name,
    phone: address.phone,
    street: address.street,
    city: address.city,
    province: address.province,
    postal_code: address.postal_code,
   )
   total = 0

   transaction do
    # urutatan tetap supaya ada dua checkout bersamaan gak saling nunggu
    cart.cart_items.includes(:product).order(:product_id).each do |item|
      product = item.product
      product.lock!

      if item.quantity > product.stock
        order.errors.add(:base, "Stok produk #{product.name} tidak cukup")
        raise ActiveRecord::Rollback
      end

      order.order_items.build(
        product: product,
        product_name: product.name,
        quantity: item.quantity,
        unit_price: product.price,
      )

      # transaksi berhasil, kurangi stok produk
      product.update!(stock: product.stock - item.quantity)
      total+= item.quantity * product.price
    end

    order.total = total
    order.save!
    cart.cart_items.destroy_all
  end

    order
  end

  # nil bila pesanan boleh diajukan retur; kalau tidak, teks alasannya
  def return_blocker
    return "Pesanan belum diterima." unless completed? && completed_at
    return "Batas pengajuan pengembalian sudah lewat." if completed_at < Rails.configuration.x.returns.window_days.days.ago
    return "Pesanan ini tidak punya pembayaran yang lunas." unless payments.confirmed.exists?
    return "Dana pesanan ini sudah dikembalikan atau sedang diproses." if refunds.where(status: %i[requested succeeded]).exists?
    return "Pesanan ini sudah punya permintaan pengembalian." if active_return_request

    nil
  end

  # request pengembalian barang dimana statusnya belum dibatalkan
  def active_return_request = return_requests.where.not(status: :canceled).first

  # pemabayran terbaru bisa nil jika belum ada pembayaran
  def latest_payment
    payments.order(:created_at, :id).last
  end

  # true jika user belum bayar dan belum ada pembayaran yang diterima bisa unggah bukti pembayaran, atau jika user sudah bayar tapi pembayaran ditolak bisa unggah bukti pembayaran lagi
  def awaiting_payment?
   # pembayaran pending atau pembayaran terakhir ditolak atau gagal, maka pesanan dianggap menunggu pembayaran. Jika belum ada pembayaran sama sekali, pesanan juga dianggap menunggu pembayaran.
   pending? && (latest_payment.nil? || latest_payment.rejected? || latest_payment.failed?)
  end

  # true kalau pelanggan sudah mengirim bukti bayar dan admin belum memeriksanya.
  # Status pesanan tetap pending sampai admin mengonfirmasi, jadi ini dibaca dari pembayarannya.
  def awaiting_verification?
    pending? && payments.any?(&:submitted?)
  end

  # batas waktu pembayaran; setelah lewat, pesanan dibatalkan otomatis oleh ExpireUnpaidOrdersJob
  def payment_deadline
    created_at + Rails.configuration.x.payment.deadline_hours.hours
  end

  # --- Aksi admin ---------------------------------------------------------
  # Semua method di bawah mengembalikan true kalau berhasil, false kalau
  # status pesanan saat ini tidak mengizinkan aksinya.


  # paid -> shipped, dengan kurir dan nomor resi
  def ship(courier:, tracking_number:)
    return false unless paid?

    assign_attributes(
      status: :shipped,
      courier: courier,
      tracking_number: tracking_number.to_s.strip,
      shipped_at: Time.current
    )
    save(context: :ship)
  end

  def receive  = finish_shipped   # pelanggan
  # shipped -> completed  admin dan job action
  def complete
   finish_shipped
  end

  # pending / paid -> canceled, stok dikembalikan
  def cancel(gateway: Gateway.current)
    hasil = false
    tagihan = [] # tagihan yang sudah dibayar tidak dibatalkan, tapi yang menunggu pembayaran dibatalkan supaya tidak menggantung
    refunds_baru = []   # refund yang dibuat di dalam kunci; dikirim ke gateway setelah kunci dilepas

    # with_lock: kunci baris pesanan ini, supaya dua admin yang menekan
    # "Batalkan" bersamaan tidak mengembalikan stok dua kali
    with_lock do
      if pending? || paid?
        order_items.includes(:product).order(:product_id).each do |item|
          product = item.product
          product.lock! # kunci supaya produk tidak diubah admin lain bersamaan
          product.update!(stock: product.stock + item.quantity)
        end

        # batalkan semua pembayaran yang menunggu pembayaran, supaya tidak menggantung di gateway. Yang sudah dibayar tidak dibatalkan, tapi status pesanan tetap canceled.
        payments.waiting.each do |payment|
          payment.update!(status: :canceled)
          # << digunakan untuk menambahkan elemen ke array. Dalam hal ini, setiap pembayaran yang dibatalkan ditambahkan ke array tagihan, sehingga kita dapat melacak pembayaran yang telah dibatalkan.
          tagihan << payment
        end

        # buat refund untuk semua pembayaran yang sudah dikonfirmasi, supaya uangnya dikembalikan ke pelanggan. Yang belum dibayar tidak perlu direfund.
        payments.confirmed.each do |payment|
          refunds_baru << Refund.request!(payment: payment, reason: "Pesanan dibatalkan")
        end

        canceled!
        hasil = true
      end
    end

    # panggilan ke gateway setelah kunci dilepas; kegagalan di sini tidak memengaruhi status pesanan, tapi dicatat di log supaya bisa diperiksa admin.
    tagihan.each do |payment|
      gateway.cancel_charge(payment)
      rescue StandardError => e
        Rails.logger.error("[gateway] gagal membatalkan tagihan payment #{payment.id}: #{e.class}: #{e.message}")
    end

    # buat job untuk mengirim refund ke gateway. Job ini dijalankan setelah kunci dilepas supaya tidak menunggu lama di dalam transaksi database.
    refunds_baru.each { |refund| SubmitRefundJob.perform_later(refund.id) if refund.payment.gateway? }

    hasil
  end

# Pelanggan boleh membatalkan selama belum ada uang atau bukti yang sedang diperiksa.
def cancelable_by_customer?
  pending? && (awaiting_payment? || latest_payment&.waiting? || false)
end

  # Dipakai job. Syaratnya dicek ulang setelah pesanan dikunci, karena sejak
  # job mencari daftar sampai giliran pesanan ini, pelanggan bisa saja baru
  # mengunggah bukti bayar.
  def cancel_if_expired
    with_lock do
      cancel if Order.expired_unpaid.exists?(id: id)
    end
  end

  # Invoice hanya ada untuk pesanan yang pernah dibayar. Pesanan pending hanya punya "ringkasan pesanan".
  def invoiced? = invoice_number.present?

  private

  # Format: INV/20261202/000123 (tanggal dibayar zona Jakarta + id pesanan, jadi unik tanpa penghitung terpisah)
  def assign_invoice_number
    update_column(:invoice_number, format("INV/%s/%06d", Time.current.strftime("%Y%m%d"), id))
  end

  # Dipakai di callback complete
  def finish_shipped
    with_lock do
      return false unless shipped?

      update!(status: :completed, completed_at: Time.current)
      true
    end
  end

# validasi untuk memastikan bahwa kurir yang dipilih ada dalam daftar COURIERS dan nomor resi tidak kosong. Jika salah satu dari kondisi ini tidak terpenuhi, akan menambahkan pesan kesalahan ke objek pesanan.
def shipping_info_present
  errors.add(:base, "Kurir harus dipilih") unless COURIERS.include?(courier)
  errors.add(:base, "Nomor resi wajib diisi") if tracking_number.blank?
end
end
