module PesananTestHelper
  # membuat pesanan berisi satu produk, status bisa diatur (default completed)
  def buat_pesanan(user:, produk:, status: :completed)
    pesanan = Order.create!(
      user: user, status: status, total: produk.price,
      recipient_name: "Budi", phone: "08123456789", street: "Jl. Mawar 1",
      city: "Bandung", province: "Jawa Barat", postal_code: "40111"
    )
    pesanan.order_items.create!(product: produk, product_name: produk.name,
                                quantity: 1, unit_price: produk.price)
    pesanan
  end

  # pesanan completed dan lunas (pembayaran confirmed) yang selesai pada waktu tertentu.
  # Default user dan produk diambil dari @user dan @produk milik tes yang memanggil.
  def buat_pesanan_selesai(user: @user, produk: @produk, completed_at: 1.day.ago)
    pesanan = buat_pesanan(user: user, produk: produk, status: :completed)
    pesanan.update!(completed_at: completed_at)
    pesanan.payments.create!(channel: :gateway, status: :confirmed, amount: produk.price,
                             external_id: "ch_#{SecureRandom.hex(4)}", paid_at: completed_at)
    pesanan
  end

  # permintaan retur valid dengan satu foto PNG; status akhirnya bisa diatur
  def buat_permintaan_retur(pesanan, status: :requested)
    permintaan = ReturnRequest.new(order: pesanan, user: pesanan.user, reason: "Barang rusak")
    permintaan.photos.attach(io: StringIO.new("x"), filename: "a.png", content_type: "image/png", identify: false)
    permintaan.save!
    permintaan.update_columns(status: ReturnRequest.statuses[status])
    permintaan
  end

  # refund untuk pembayaran confirmed milik pesanan, dengan status yang bisa diatur
  def buat_refund(pesanan, status: :requested)
    pembayaran = pesanan.payments.confirmed.first or raise "pesanan tidak punya pembayaran confirmed"
    Refund.request!(payment: pembayaran, reason: "Uji").tap { |refund| refund.update!(status: status) unless status == :requested }
  end

  # permintaan retur yang sudah disetujui dan resi pengiriman baliknya sudah diisi (status shipped_back)
  def buat_retur_dikirim_balik(pesanan, kurir: "SiCepat", resi: "SCP12345")
    buat_permintaan_retur(pesanan).tap do |retur|
      retur.approve
      retur.ship_back(courier: kurir, tracking_number: resi)
    end
  end
end
