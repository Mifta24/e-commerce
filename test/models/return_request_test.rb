require "test_helper"

class ReturnRequestTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :completed)
    @order.update!(completed_at: Time.current)
    # pesanan yang memenuhi syarat retur (Task 2): lunas lewat pembayaran confirmed
    @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                            external_id: "ch_retur1", paid_at: Time.current)
  end

  # permintaan valid dengan satu foto PNG kecil; atribut bisa ditimpa
  def bangun(**atribut)
    foto = atribut.delete(:photos) { [ berkas ] }
    permintaan = ReturnRequest.new({ order: @order, user: @user, reason: "Barang rusak" }.merge(atribut))
    foto.each { |f| permintaan.photos.attach(f) }
    permintaan
  end

  def berkas(isi: "x", tipe: "image/png", nama: "bukti.png")
    { io: StringIO.new(isi), filename: nama, content_type: tipe, identify: false }
  end

  test "permintaan valid tersimpan dengan status requested" do
    permintaan = bangun
    assert permintaan.save, permintaan.errors.full_messages.to_sentence

    assert permintaan.reload.requested?
    assert_equal 1, permintaan.photos.count
  end

  test "daftar alasan retur persis seperti di spec" do
    assert_equal [ "Barang rusak", "Tidak sesuai deskripsi", "Salah kirim", "Jumlah kurang", "Lainnya" ],
                 ReturnRequest::REASONS
  end

  test "setiap alasan dalam daftar diterima" do
    ReturnRequest::REASONS.each do |alasan|
      permintaan = bangun(reason: alasan, description: "rinci")
      assert permintaan.valid?, "alasan #{alasan} harus valid: #{permintaan.errors.full_messages.to_sentence}"
    end
  end

  test "alasan di luar daftar ditolak" do
    permintaan = bangun(reason: "Bosan")

    assert_not permintaan.valid?
    assert permintaan.errors[:reason].any?
  end

  test "alasan wajib" do
    permintaan = bangun(reason: nil)

    assert_not permintaan.valid?
    assert permintaan.errors[:reason].any?
  end

  test "deskripsi wajib bila alasan Lainnya" do
    permintaan = bangun(reason: "Lainnya", description: "")

    assert_not permintaan.valid?
    assert permintaan.errors[:description].any?
  end

  test "deskripsi opsional untuk alasan selain Lainnya" do
    assert bangun(reason: "Salah kirim", description: nil).valid?
  end

  # ---- foto ----

  test "tanpa foto ditolak" do
    permintaan = bangun(photos: [])

    assert_not permintaan.valid?
    assert permintaan.errors[:photos].any?
  end

  test "tiga foto boleh" do
    assert bangun(photos: [ berkas, berkas(nama: "b.png"), berkas(nama: "c.png") ]).valid?
  end

  test "empat foto ditolak" do
    permintaan = bangun(photos: Array.new(4) { |i| berkas(nama: "f#{i}.png") })

    assert_not permintaan.valid?
    assert permintaan.errors[:photos].any?
  end

  test "foto yang bukan gambar ditolak" do
    permintaan = bangun(photos: [ berkas(tipe: "application/pdf", nama: "bukti.pdf") ])

    assert_not permintaan.valid?
    assert permintaan.errors[:photos].any?
  end

  test "JPG, PNG, dan WebP diterima" do
    { "image/jpeg" => "a.jpg", "image/png" => "a.png", "image/webp" => "a.webp" }.each do |tipe, nama|
      assert bangun(photos: [ berkas(tipe: tipe, nama: nama) ]).valid?, "#{tipe} harus diterima"
    end
  end

  test "foto lebih dari 5 MB ditolak" do
    permintaan = bangun(photos: [ berkas(isi: "x" * (5.megabytes + 1)) ])

    assert_not permintaan.valid?
    assert permintaan.errors[:photos].any?
  end

  test "foto tepat 5 MB boleh" do
    assert bangun(photos: [ berkas(isi: "x" * 5.megabytes) ]).valid?
  end

  test "satu foto buruk di antara foto baik membuat permintaan ditolak" do
    permintaan = bangun(photos: [ berkas, berkas(tipe: "application/pdf", nama: "x.pdf") ])

    assert_not permintaan.valid?
  end

  # ---- satu permintaan aktif per pesanan ----

  test "satu pesanan hanya boleh punya satu permintaan yang tidak dibatalkan" do
    bangun.save!

    assert_raises(ActiveRecord::RecordNotUnique) { bangun.save(validate: false) }
  end

  test "permintaan yang dibatalkan tidak menghalangi permintaan baru" do
    pertama = bangun.tap(&:save!)
    pertama.update_columns(status: ReturnRequest.statuses[:canceled])

    kedua = bangun
    assert kedua.save, kedua.errors.full_messages.to_sentence
  end

  test "semua status selain canceled menghalangi permintaan baru" do
    pertama = bangun.tap(&:save!)

    (ReturnRequest.statuses.keys - [ "canceled" ]).each do |status|
      pertama.update_columns(status: ReturnRequest.statuses[status])

      assert_raises(ActiveRecord::RecordNotUnique, "status #{status} harus menghalangi") do
        bangun.save(validate: false)
      end
    end
  end

  test "active_return_request mengabaikan yang dibatalkan" do
    assert_nil @order.active_return_request

    permintaan = bangun.tap(&:save!)
    assert_equal permintaan, @order.active_return_request

    permintaan.update_columns(status: ReturnRequest.statuses[:canceled])
    assert_nil @order.reload.active_return_request
  end

  test "pesanan dan pelanggan punya daftar permintaannya" do
    permintaan = bangun.tap(&:save!)

    assert_includes @order.return_requests, permintaan
    assert_includes @user.return_requests, permintaan
  end

  test "pesanan yang punya permintaan tidak bisa dihapus diam-diam" do
    bangun.save!

    assert_not @order.destroy
  end

  # ---- syarat pengajuan (tahap 2, Task 2) ----

  test "tidak bisa dibuat untuk pesanan yang tidak memenuhi syarat" do
    @order.update_columns(completed_at: 8.days.ago)
    permintaan = bangun

    assert_not permintaan.valid?
    assert_includes permintaan.errors[:base], "Batas pengajuan pengembalian sudah lewat."
  end

  test "tidak bisa dibuat atas nama pelanggan lain" do
    lain = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    permintaan = bangun(user: lain)

    assert_not permintaan.valid?
    assert_includes permintaan.errors[:base], "Pesanan bukan milik pelanggan ini."
  end

  test "tidak bisa dibuat kedua kalinya untuk pesanan yang sama lewat validasi" do
    bangun.save!
    kedua = bangun

    assert_not kedua.valid?
    assert_includes kedua.errors[:base], "Pesanan ini sudah punya permintaan pengembalian."
  end

  test "syarat tidak diperiksa lagi saat permintaan lama diubah" do
    permintaan = bangun.tap(&:save!)
    @order.update_columns(completed_at: 30.days.ago) # batas waktu sudah lewat

    assert permintaan.update(status: :approved, admin_note: "Disetujui"),
           permintaan.errors.full_messages.to_sentence
    assert permintaan.reload.approved?
  end

  # ---- transisi: approve, reject, cancel (tahap 3, Task 1) ----

  def buat_permintaan(status: :requested)
    bangun.tap(&:save!).tap do |permintaan|
      permintaan.update_columns(status: ReturnRequest.statuses[status]) unless status == :requested
    end
  end

  # satu pesanan hanya boleh punya satu permintaan aktif, jadi tes yang mengulang membersihkan dulu
  def hapus_permintaan
    ReturnRequest.where(order: @order).delete_all
  end

  def status_selain(*dikecualikan)
    ReturnRequest.statuses.keys.map(&:to_sym) - dikecualikan
  end

  test "approve menyetujui permintaan dan mengisi batas kirim balik" do
    permintaan = buat_permintaan
    sekarang   = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(sekarang) { assert permintaan.approve(admin_note: "Silakan kirim barangnya") }

    permintaan.reload
    assert permintaan.approved?
    assert_equal sekarang, permintaan.approved_at
    assert_equal sekarang + 7.days, permintaan.ship_back_deadline
    assert_equal "Silakan kirim barangnya", permintaan.admin_note
    assert_nil permintaan.resolved_at
  end

  test "approve tanpa catatan boleh" do
    permintaan = buat_permintaan

    assert permintaan.approve

    assert permintaan.reload.approved?
    assert_nil permintaan.admin_note
  end

  test "approve memangkas spasi dan menyimpan catatan kosong sebagai nil" do
    permintaan = buat_permintaan

    permintaan.approve(admin_note: "  Halo  ", internal_note: "   ")

    assert_equal "Halo", permintaan.reload.admin_note
    assert_nil permintaan.internal_note
  end

  test "approve dari status selain requested ditolak" do
    status_selain(:requested).each do |status|
      permintaan = buat_permintaan(status: status)

      assert_not permintaan.approve, "approve harus false untuk #{status}"

      assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, permintaan.reload.status
      assert_nil permintaan.approved_at
      assert_nil permintaan.ship_back_deadline
      hapus_permintaan
    end
  end

  test "approve dua kali: yang kedua false dan batas kirim balik tidak bergeser" do
    permintaan = buat_permintaan
    sekarang   = Time.zone.local(2026, 12, 1, 10, 0, 0)
    travel_to(sekarang) { permintaan.approve }

    travel_to(sekarang + 1.day) { assert_not permintaan.approve }

    assert_equal sekarang, permintaan.reload.approved_at
    assert_equal sekarang + 7.days, permintaan.ship_back_deadline
  end

  test "approve setelah dibatalkan pelanggan gagal" do
    permintaan = buat_permintaan
    permintaan.cancel

    assert_not permintaan.approve
    assert permintaan.reload.canceled?
    assert_nil permintaan.approved_at
  end

  test "reject menolak dengan catatan dan mengisi resolved_at" do
    permintaan = buat_permintaan
    sekarang   = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(sekarang) { assert permintaan.reject(admin_note: "Foto tidak menunjukkan kerusakan") }

    permintaan.reload
    assert permintaan.rejected?
    assert_equal "Foto tidak menunjukkan kerusakan", permintaan.admin_note
    assert_equal sekarang, permintaan.resolved_at
    assert_nil permintaan.approved_at
  end

  test "reject tanpa catatan ditolak" do
    [ nil, "", "   " ].each do |catatan|
      permintaan = buat_permintaan

      assert_not permintaan.reject(admin_note: catatan), "catatan #{catatan.inspect} harus ditolak"

      assert_includes permintaan.errors[:admin_note], "wajib diisi saat menolak"
      assert permintaan.reload.requested?
      assert_nil permintaan.resolved_at
      hapus_permintaan
    end
  end

  test "reject dari status selain requested ditolak" do
    status_selain(:requested).each do |status|
      permintaan = buat_permintaan(status: status)

      assert_not permintaan.reject(admin_note: "Alasan"), "reject harus false untuk #{status}"

      assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, permintaan.reload.status
      hapus_permintaan
    end
  end

  test "cancel membatalkan permintaan requested dan approved dan mengisi resolved_at" do
    %i[requested approved].each do |status|
      permintaan = buat_permintaan(status: status)

      assert permintaan.cancel, "cancel harus berhasil dari #{status}"

      assert permintaan.reload.canceled?
      assert_not_nil permintaan.resolved_at
      hapus_permintaan
    end
  end

  test "cancel dari status lain, termasuk rejected dan canceled, ditolak" do
    status_selain(:requested, :approved).each do |status|
      permintaan = buat_permintaan(status: status)

      assert_not permintaan.cancel, "cancel harus false untuk #{status}"

      assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, permintaan.reload.status
      assert_nil permintaan.resolved_at
      hapus_permintaan
    end
  end

  test "internal_note tersimpan pada approve dan reject" do
    disetujui = buat_permintaan
    disetujui.approve(admin_note: "Silakan", internal_note: "Pelanggan langganan")
    assert_equal "Pelanggan langganan", disetujui.reload.internal_note

    hapus_permintaan
    ditolak = buat_permintaan
    ditolak.reject(admin_note: "Tidak sesuai", internal_note: "Curiga penipuan")
    assert_equal "Curiga penipuan", ditolak.reload.internal_note
  end

  test "transisi tidak membuat refund, tidak mengubah stok, dan tidak mengubah status pesanan" do
    pesanan = [ @order, buat_pesanan_selesai, buat_pesanan_selesai ]
    permintaan = pesanan.map { |p| buat_permintaan_retur(p) }

    assert_no_difference -> { Refund.count } do
      permintaan[0].approve
      permintaan[1].reject(admin_note: "Ditolak")
      permintaan[2].cancel
    end

    assert_equal 3, @produk.reload.stock
    pesanan.each { |p| assert p.reload.completed?, "pesanan harus tetap completed" }
  end

  # Dua admin membuka halaman yang sama: objek kedua masih "mengira" statusnya requested.
  test "objek basi tidak mengulang efek: status dibaca ulang di dalam kunci" do
    permintaan = buat_permintaan
    basi_1 = ReturnRequest.find(permintaan.id)
    basi_2 = ReturnRequest.find(permintaan.id)
    basi_3 = ReturnRequest.find(permintaan.id)
    sekarang = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(sekarang) { assert basi_1.approve }

    travel_to(sekarang + 2.days) do
      assert_not basi_2.approve, "approve kedua dari objek basi harus ditolak"
      assert_not basi_3.reject(admin_note: "Terlambat"), "reject dari objek basi harus ditolak"
    end

    permintaan.reload
    assert permintaan.approved?
    assert_equal sekarang, permintaan.approved_at
    assert_equal sekarang + 7.days, permintaan.ship_back_deadline
    assert_nil permintaan.resolved_at
  end

  test "objek basi tidak bisa membatalkan permintaan yang sudah ditolak" do
    permintaan = buat_permintaan
    basi = ReturnRequest.find(permintaan.id)
    permintaan.reject(admin_note: "Ditolak")

    assert_not basi.cancel

    assert permintaan.reload.rejected?
  end

  # ---- resi kirim balik: ship_back (tahap 4, Task 1) ----

  def buat_disetujui(waktu: nil)
    permintaan = buat_permintaan
    if waktu
      travel_to(waktu) { permintaan.approve }
    else
      permintaan.approve
    end
    permintaan.reload
  end

  test "ship_back mengisi kurir, resi, dan waktu kirim" do
    permintaan = buat_disetujui

    assert permintaan.ship_back(courier: "JNE", tracking_number: "  JNE123456  "),
           permintaan.errors.full_messages.to_sentence

    permintaan.reload
    assert permintaan.shipped_back?
    assert_equal "JNE", permintaan.return_courier
    assert_equal "JNE123456", permintaan.return_tracking_number
    assert_in_delta Time.current, permintaan.shipped_back_at, 5.seconds
    assert_nil permintaan.resolved_at
  end

  test "ship_back menerima setiap kurir dalam daftar" do
    Order::COURIERS.each do |kurir|
      permintaan = buat_disetujui

      assert permintaan.ship_back(courier: kurir, tracking_number: "RESI1"), "kurir #{kurir} harus diterima"
      hapus_permintaan
    end
  end

  test "ship_back menolak kurir di luar daftar" do
    [ "Kurir Gelap", "", nil ].each do |kurir|
      permintaan = buat_disetujui

      assert_not permintaan.ship_back(courier: kurir, tracking_number: "RESI1"), "kurir #{kurir.inspect} harus ditolak"

      assert permintaan.errors[:return_courier].any?
      assert permintaan.reload.approved?
      assert_nil permintaan.return_courier
      assert_nil permintaan.shipped_back_at
      hapus_permintaan
    end
  end

  test "ship_back menolak resi kosong atau spasi saja" do
    [ nil, "", "   " ].each do |resi|
      permintaan = buat_disetujui

      assert_not permintaan.ship_back(courier: "JNE", tracking_number: resi), "resi #{resi.inspect} harus ditolak"

      assert permintaan.errors[:return_tracking_number].any?
      assert permintaan.reload.approved?
      assert_nil permintaan.return_tracking_number
      hapus_permintaan
    end
  end

  test "ship_back dari status selain approved ditolak" do
    status_selain(:approved).each do |status|
      permintaan = buat_permintaan(status: status)

      assert_not permintaan.ship_back(courier: "JNE", tracking_number: "RESI1"), "ship_back harus false untuk #{status}"

      assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, permintaan.reload.status
      assert_nil permintaan.shipped_back_at
      hapus_permintaan
    end
  end

  test "ship_back sebelum batas waktu berhasil" do
    awal       = Time.zone.local(2026, 12, 1, 10, 0, 0)
    permintaan = buat_disetujui(waktu: awal)
    batas      = permintaan.ship_back_deadline

    travel_to(batas - 1.second) { assert permintaan.ship_back(courier: "JNE", tracking_number: "RESI1") }
  end

  test "ship_back tepat pada batas waktu masih berhasil" do
    permintaan = buat_disetujui(waktu: Time.zone.local(2026, 12, 1, 10, 0, 0))

    travel_to(permintaan.ship_back_deadline) { assert permintaan.ship_back(courier: "JNE", tracking_number: "RESI1") }
  end

  test "ship_back sesudah batas waktu ditolak" do
    permintaan = buat_disetujui(waktu: Time.zone.local(2026, 12, 1, 10, 0, 0))

    travel_to(permintaan.ship_back_deadline + 1.second) do
      assert_not permintaan.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert_includes permintaan.errors[:base], "Batas pengiriman barang sudah lewat."
    assert permintaan.reload.approved?
    assert_nil permintaan.return_tracking_number
    assert_nil permintaan.shipped_back_at
  end

  test "ship_back dua kali: yang kedua false dan resi tidak berubah" do
    permintaan = buat_disetujui
    permintaan.ship_back(courier: "JNE", tracking_number: "PERTAMA")

    assert_not permintaan.ship_back(courier: "SiCepat", tracking_number: "KEDUA")

    assert_equal "JNE", permintaan.reload.return_courier
    assert_equal "PERTAMA", permintaan.return_tracking_number
  end

  test "objek basi tidak bisa mengirim resi untuk permintaan yang sudah dibatalkan" do
    permintaan = buat_disetujui
    basi = ReturnRequest.find(permintaan.id)
    permintaan.cancel

    assert_not basi.ship_back(courier: "JNE", tracking_number: "RESI1")

    assert permintaan.reload.canceled?
    assert_nil permintaan.return_tracking_number
  end

  test "pelanggan tidak bisa membatalkan setelah barang dikirim balik" do
    permintaan = buat_disetujui
    permintaan.ship_back(courier: "JNE", tracking_number: "RESI1")

    assert_not permintaan.cancel

    assert permintaan.reload.shipped_back?
    assert_nil permintaan.resolved_at
  end

  test "ship_back tidak membuat refund, tidak mengubah stok, dan tidak mengubah status pesanan" do
    permintaan = buat_disetujui

    assert_no_difference -> { Refund.count } do
      permintaan.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert_equal 3, @produk.reload.stock
    assert @order.reload.completed?
  end

  # ---- pemeriksaan barang: accept, reject_item, mark_not_received (tahap 5, Task 2) ----

  KEPUTUSAN = %i[accept reject_item mark_not_received].freeze

  # pesanan dengan dua barang berbeda (jumlah 1 dan 2) supaya stok per barang bisa diuji
  def tambah_barang_kedua
    @produk2 = Product.create!(name: "Produk B", price: 5_000, stock: 5)
    @order.order_items.create!(product: @produk2, product_name: @produk2.name, quantity: 2, unit_price: 5_000)
  end

  def buat_dikirim_balik
    permintaan = buat_permintaan
    permintaan.approve
    permintaan.ship_back(courier: "JNE", tracking_number: "RESI1")
    permintaan.reload
  end

  def pembayaran = @order.payments.confirmed.first

  def stok = [ @produk.reload.stock, (@produk2&.reload&.stock) ]

  test "accept menambah stok tiap barang sebesar jumlahnya" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik

    assert permintaan.accept(admin_note: "Barang layak"), permintaan.errors.full_messages.to_sentence

    assert_equal [ 4, 7 ], stok
  end

  test "accept membuat satu refund penuh untuk pembayaran confirmed dan menautkannya" do
    permintaan = buat_dikirim_balik

    assert_difference -> { Refund.count }, 1 do
      permintaan.accept(admin_note: "Barang layak")
    end

    refund = permintaan.reload.refund
    assert_not_nil refund
    assert_equal pembayaran, refund.payment
    assert_equal @order, refund.order
    assert_equal 10_000, refund.amount
    assert_equal "Retur disetujui", refund.reason
    assert refund.requested?
  end

  test "accept mengisi status, waktu, dan catatan" do
    permintaan = buat_dikirim_balik

    permintaan.accept(admin_note: "Barang layak", internal_note: "Kondisi mulus")

    permintaan.reload
    assert permintaan.accepted?
    assert_in_delta Time.current, permintaan.received_at, 5.seconds
    assert_in_delta Time.current, permintaan.resolved_at, 5.seconds
    assert_equal "Barang layak", permintaan.admin_note
    assert_equal "Kondisi mulus", permintaan.internal_note
  end

  test "accept untuk pembayaran gateway menjadwalkan SubmitRefundJob" do
    permintaan = buat_dikirim_balik

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      permintaan.accept(admin_note: "Barang layak")
    end

    assert_enqueued_with(job: SubmitRefundJob, args: [ permintaan.reload.refund.id ])
  end

  test "accept untuk pembayaran manual tidak menjadwalkan SubmitRefundJob" do
    pembayaran.update_columns(channel: Payment.channels[:manual])
    permintaan = buat_dikirim_balik

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert permintaan.accept(admin_note: "Barang layak")
    end

    assert permintaan.reload.refund.requested?
  end

  test "accept tidak mengubah status pesanan" do
    permintaan = buat_dikirim_balik

    permintaan.accept(admin_note: "Barang layak")

    assert @order.reload.completed?
  end

  test "accept dua kali: stok bertambah sekali dan hanya satu refund" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik
    permintaan.accept(admin_note: "Barang layak")

    assert_no_difference -> { Refund.count } do
      assert_not permintaan.accept(admin_note: "Barang layak lagi")
    end

    assert_equal [ 4, 7 ], stok
    assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
  end

  test "objek basi tidak bisa meng-accept lagi" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik
    basi = ReturnRequest.find(permintaan.id)
    permintaan.accept(admin_note: "Admin pertama")

    assert_no_difference -> { Refund.count } do
      assert_not basi.accept(admin_note: "Admin kedua")
    end

    assert_equal [ 4, 7 ], stok
    assert_equal "Admin pertama", permintaan.reload.admin_note
  end

  test "accept tanpa pembayaran confirmed ditolak utuh: stok, refund, dan status tidak berubah" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik
    pembayaran.update_columns(status: Payment.statuses[:rejected])

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert_no_difference -> { Refund.count } do
        assert_not permintaan.accept(admin_note: "Barang layak")
      end
    end

    assert_includes permintaan.errors[:base], "Pesanan ini tidak punya pembayaran yang lunas."
    assert_equal [ 3, 5 ], stok
    assert permintaan.reload.shipped_back?
    assert_nil permintaan.refund_id
    assert_nil permintaan.resolved_at
  end

  test "accept yang gagal di tengah membatalkan seluruh perubahan termasuk stok" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik
    pembayaran.update_columns(amount: 0) # Refund.request! akan gagal validasi setelah stok dihitung

    assert_no_difference -> { Refund.count } do
      assert_raises(ActiveRecord::RecordInvalid) { permintaan.accept(admin_note: "Barang layak") }
    end

    assert_equal [ 3, 5 ], stok, "stok harus kembali seperti semula"
    assert permintaan.reload.shipped_back?
  end

  test "accept saat sudah ada refund aktif tidak membuat refund kedua" do
    permintaan = buat_dikirim_balik
    sudah_ada = Refund.request!(payment: pembayaran, reason: "Refund lain")

    assert_no_difference -> { Refund.count } do
      assert permintaan.accept(admin_note: "Barang layak")
    end

    assert_equal sudah_ada.id, permintaan.reload.refund_id
    assert_equal 4, @produk.reload.stock, "barangnya tetap kembali ke stok"
  end

  test "refund lama yang gagal tidak menghalangi refund baru" do
    permintaan = buat_dikirim_balik
    lama = Refund.request!(payment: pembayaran, reason: "Lama")
    lama.update!(status: :failed)

    assert_difference -> { Refund.count }, 1 do
      assert permintaan.accept(admin_note: "Barang layak")
    end

    baru = permintaan.reload.refund
    assert_not_equal lama.id, baru.id
    assert baru.requested?
  end

  test "reject_item menandai barang tidak layak tanpa stok dan tanpa refund" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik

    assert_no_difference -> { Refund.count } do
      assert permintaan.reject_item(admin_note: "Layar retak karena jatuh", internal_note: "Foto disimpan")
    end

    permintaan.reload
    assert permintaan.item_rejected?
    assert_equal "Layar retak karena jatuh", permintaan.admin_note
    assert_equal "Foto disimpan", permintaan.internal_note
    assert_in_delta Time.current, permintaan.received_at, 5.seconds
    assert_in_delta Time.current, permintaan.resolved_at, 5.seconds
    assert_nil permintaan.refund_id
    assert_equal [ 3, 5 ], stok
    assert @order.reload.completed?
  end

  test "mark_not_received menutup permintaan tanpa stok, tanpa refund, dan tanpa received_at" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik

    assert_no_difference -> { Refund.count } do
      assert permintaan.mark_not_received(admin_note: "Paket tidak pernah tiba", internal_note: "Resi palsu")
    end

    permintaan.reload
    assert permintaan.not_received?
    assert_equal "Paket tidak pernah tiba", permintaan.admin_note
    assert_equal "Resi palsu", permintaan.internal_note
    assert_nil permintaan.received_at
    assert_in_delta Time.current, permintaan.resolved_at, 5.seconds
    assert_nil permintaan.refund_id
    assert_equal [ 3, 5 ], stok
    assert @order.reload.completed?
  end

  test "ketiga keputusan mewajibkan catatan untuk pelanggan" do
    tambah_barang_kedua
    permintaan = buat_dikirim_balik

    KEPUTUSAN.each do |keputusan|
      [ nil, "", "   " ].each do |catatan|
        assert_no_difference -> { Refund.count } do
          assert_not permintaan.public_send(keputusan, admin_note: catatan), "#{keputusan} dengan catatan #{catatan.inspect} harus ditolak"
        end

        assert_includes permintaan.errors[:admin_note], "wajib diisi untuk keputusan pemeriksaan"
        assert permintaan.reload.shipped_back?
        assert_equal [ 3, 5 ], stok
      end
    end
  end

  test "ketiga keputusan hanya sah dari shipped_back" do
    tambah_barang_kedua

    KEPUTUSAN.each do |keputusan|
      status_selain(:shipped_back).each do |status|
        permintaan = buat_permintaan(status: status)

        assert_no_difference -> { Refund.count } do
          assert_not permintaan.public_send(keputusan, admin_note: "Catatan"), "#{keputusan} harus false untuk #{status}"
        end

        assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
        assert_equal status.to_s, permintaan.reload.status
        assert_equal [ 3, 5 ], stok
        hapus_permintaan
      end
    end
  end

  test "keputusan dua kali pada permintaan yang sama: yang kedua ditolak" do
    permintaan = buat_dikirim_balik
    permintaan.mark_not_received(admin_note: "Tidak sampai")

    assert_not permintaan.accept(admin_note: "Ternyata ada")
    assert_not permintaan.reject_item(admin_note: "Ternyata rusak")

    assert permintaan.reload.not_received?
    assert_equal 3, @produk.reload.stock
  end

  test "dari accepted, item_rejected, dan not_received tidak ada transisi keluar" do
    %i[accepted item_rejected not_received].each do |status|
      permintaan = buat_permintaan(status: status)

      assert_not permintaan.cancel, "cancel dari #{status}"
      assert_not permintaan.approve, "approve dari #{status}"
      assert_not permintaan.reject(admin_note: "x"), "reject dari #{status}"
      assert_not permintaan.ship_back(courier: "JNE", tracking_number: "R1"), "ship_back dari #{status}"

      assert_equal status.to_s, permintaan.reload.status
      hapus_permintaan
    end
  end

  test "internal_note tersimpan pada ketiga keputusan" do
    # accept paling akhir: sesudah itu pesanan punya refund, sehingga tidak bisa diajukan retur baru
    KEPUTUSAN.reverse_each do |keputusan|
      permintaan = buat_dikirim_balik

      permintaan.public_send(keputusan, admin_note: "Catatan", internal_note: "Rahasia #{keputusan}")

      assert_equal "Rahasia #{keputusan}", permintaan.reload.internal_note
      hapus_permintaan
    end
  end

  # ---- kedaluwarsa: expirable dan expire (tahap 6, Task 1) ----

  def buat_disetujui_pada_awal
    buat_disetujui(waktu: Time.zone.local(2026, 12, 1, 10, 0, 0))
  end

  test "expirable memuat permintaan approved yang batas kirim baliknya sudah lewat" do
    permintaan = buat_disetujui_pada_awal

    travel_to(permintaan.ship_back_deadline + 1.second) do
      assert_includes ReturnRequest.expirable, permintaan
    end
  end

  test "expirable tidak memuat permintaan yang batasnya belum lewat" do
    permintaan = buat_disetujui_pada_awal

    travel_to(permintaan.ship_back_deadline - 1.second) do
      assert_not_includes ReturnRequest.expirable, permintaan
    end
  end

  test "tepat pada batas waktu permintaan belum masuk expirable" do
    permintaan = buat_disetujui_pada_awal

    travel_to(permintaan.ship_back_deadline) do
      assert_not_includes ReturnRequest.expirable, permintaan
    end
  end

  test "expirable tidak memuat status selain approved walau batasnya sudah lewat" do
    status_selain(:approved).each do |status|
      permintaan = buat_permintaan(status: status)
      permintaan.update_columns(ship_back_deadline: 1.day.ago)

      assert_not_includes ReturnRequest.expirable, permintaan, "status #{status} tidak boleh ikut"
      hapus_permintaan
    end
  end

  test "expire mengubah permintaan approved yang terlambat menjadi expired dan mengisi resolved_at" do
    permintaan = buat_disetujui_pada_awal
    sekarang   = permintaan.ship_back_deadline + 1.hour

    travel_to(sekarang) { assert permintaan.expire, permintaan.errors.full_messages.to_sentence }

    permintaan.reload
    assert permintaan.expired?
    assert_equal sekarang, permintaan.resolved_at
  end

  test "expire sebelum batas waktu ditolak" do
    permintaan = buat_disetujui_pada_awal

    travel_to(permintaan.ship_back_deadline - 1.minute) do
      assert_not permintaan.expire
    end

    assert_includes permintaan.errors[:base], "Batas kirim balik belum lewat."
    assert permintaan.reload.approved?
    assert_nil permintaan.resolved_at
  end

  test "expire tepat pada batas waktu ditolak" do
    permintaan = buat_disetujui_pada_awal

    travel_to(permintaan.ship_back_deadline) { assert_not permintaan.expire }

    assert permintaan.reload.approved?
  end

  test "expire dari status selain approved ditolak" do
    status_selain(:approved).each do |status|
      permintaan = buat_permintaan(status: status)
      permintaan.update_columns(ship_back_deadline: 1.day.ago) # batas lewat: yang menolak harus status, bukan waktu

      assert_not permintaan.expire, "expire harus false untuk #{status}"

      assert_includes permintaan.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, permintaan.reload.status
      hapus_permintaan
    end
  end

  test "expire tidak mengisi catatan, tidak membuat refund, dan tidak mengubah stok atau status pesanan" do
    permintaan = buat_disetujui_pada_awal

    assert_no_difference -> { Refund.count } do
      travel_to(permintaan.ship_back_deadline + 1.hour) { permintaan.expire }
    end

    assert_nil permintaan.reload.admin_note
    assert_nil permintaan.refund_id
    assert_equal 3, @produk.reload.stock
    assert @order.reload.completed?
  end

  test "objek basi: job tidak bisa meng-expire permintaan yang baru dikirim balik" do
    permintaan = buat_disetujui_pada_awal
    basi = ReturnRequest.find(permintaan.id)

    travel_to(permintaan.ship_back_deadline - 1.minute) do
      assert permintaan.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    travel_to(permintaan.ship_back_deadline + 1.hour) do
      assert_not basi.expire, "objek basi masih mengira statusnya approved"
    end

    assert permintaan.reload.shipped_back?
    assert_nil permintaan.resolved_at
  end

  test "objek basi: resi sesudah permintaan kedaluwarsa ditolak" do
    permintaan = buat_disetujui_pada_awal
    basi = ReturnRequest.find(permintaan.id)

    travel_to(permintaan.ship_back_deadline + 1.hour) { permintaan.expire }

    travel_to(permintaan.ship_back_deadline - 1.minute) do
      assert_not basi.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert permintaan.reload.expired?
    assert_nil permintaan.return_tracking_number
  end

  test "dari expired tidak ada transisi keluar" do
    permintaan = buat_disetujui_pada_awal
    travel_to(permintaan.ship_back_deadline + 1.hour) { permintaan.expire }
    permintaan.reload

    assert_not permintaan.cancel
    assert_not permintaan.approve
    assert_not permintaan.reject(admin_note: "x")
    assert_not permintaan.ship_back(courier: "JNE", tracking_number: "R1")
    assert_not permintaan.accept(admin_note: "x")
    assert_not permintaan.reject_item(admin_note: "x")
    assert_not permintaan.mark_not_received(admin_note: "x")
    assert_not permintaan.expire

    assert permintaan.reload.expired?
  end

  test "pesanan dengan permintaan expired tidak bisa diajukan retur lagi" do
    permintaan = buat_disetujui_pada_awal
    travel_to(permintaan.ship_back_deadline + 1.hour) { permintaan.expire }

    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", @order.reload.return_blocker
  end

  # ---- menunggu_admin (tahap 6, Task 2) ----

  test "menunggu_admin memuat requested dan shipped_back saja" do
    ReturnRequest.statuses.each_key do |status|
      permintaan = buat_permintaan(status: status.to_sym)

      if %w[requested shipped_back].include?(status)
        assert_includes ReturnRequest.menunggu_admin, permintaan, "#{status} menunggu admin"
      else
        assert_not_includes ReturnRequest.menunggu_admin, permintaan, "#{status} tidak menunggu admin"
      end
      hapus_permintaan
    end
  end
end
