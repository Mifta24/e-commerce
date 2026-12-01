require "test_helper"

class ReturnRequestTest < ActiveSupport::TestCase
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
end
