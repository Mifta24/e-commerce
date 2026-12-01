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
end
