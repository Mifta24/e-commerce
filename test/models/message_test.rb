require "test_helper"
require "turbo/broadcastable/test_helper"

class MessageTest < ActiveSupport::TestCase
  include Turbo::Broadcastable::TestHelper

  setup do
    @pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @produk = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
    @percakapan = Conversation.untuk(@pembeli)
  end

  def pesan(body: "Halo", user: @pembeli, context: nil, foto: nil)
    @percakapan.messages.new(body: body, user: user, context: context).tap do |kirim|
      kirim.photo.attach(**foto) if foto
    end
  end

  # argumen untuk photo.attach; identify: false = percaya tipe yang kita sebutkan (untuk menguji penolakan)
  def berkas_foto(isi: PNG_KECIL, tipe: "image/png", nama: "a.png", identify: true)
    { io: StringIO.new(isi), filename: nama, content_type: tipe, identify: identify }
  end

  test "sah dari pembeli pemilik percakapan" do
    assert pesan.valid?
  end

  test "sah dari admin" do
    assert pesan(user: @admin).valid?
  end

  test "ditolak dari pembeli lain" do
    assert_not pesan(user: @lain).valid?
  end

  test "ditolak kalau kosong atau hanya spasi" do
    assert_not pesan(body: "").valid?
    assert_not pesan(body: "   ").valid?
  end

  test "batas panjang 1000 karakter" do
    assert pesan(body: "a" * 1000).valid?
    assert_not pesan(body: "a" * 1001).valid?
  end

  test "body dipangkas spasi tepinya" do
    assert_equal "halo", pesan(body: "  halo  ").body
  end

  test "konteks produk sah" do
    assert pesan(context: @produk).valid?
  end

  test "konteks pesanan milik pembeli sah" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    assert pesan(context: pesanan).valid?
  end

  test "konteks pesanan milik user lain ditolak" do
    pesanan = buat_pesanan(user: @lain, produk: @produk)
    assert_not pesan(context: pesanan).valid?
  end

  test "konteks selain Product dan Order ditolak" do
    assert_not pesan(context: @lain).valid?
  end

  test "pesan admin tidak boleh membawa konteks" do
    assert_not pesan(user: @admin, context: @produk).valid?
  end

  test "peran mengembalikan admin atau customer" do
    assert_equal "admin", pesan(user: @admin).peran
    assert_equal "customer", pesan.peran
  end

  test "cari_konteks menemukan produk" do
    assert_equal @produk, Message.cari_konteks(@pembeli, product_id: @produk.id)
  end

  test "cari_konteks menemukan pesanan milik pembeli" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    assert_equal pesanan, Message.cari_konteks(@pembeli, order_id: pesanan.id)
  end

  test "cari_konteks mengabaikan pesanan milik user lain" do
    pesanan = buat_pesanan(user: @lain, produk: @produk)
    assert_nil Message.cari_konteks(@pembeli, order_id: pesanan.id)
  end

  test "cari_konteks nil kalau id tidak ada atau tidak diisi" do
    assert_nil Message.cari_konteks(@pembeli, product_id: 0)
    assert_nil Message.cari_konteks(@pembeli, order_id: 0)
    assert_nil Message.cari_konteks(@pembeli)
  end

  test "cari_konteks mendahulukan product_id" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    assert_equal @produk, Message.cari_konteks(@pembeli, product_id: @produk.id, order_id: pesanan.id)
  end

  test "membuat pesan memperbarui last_message_at percakapan" do
    kirim = pesan
    kirim.save!

    assert_equal kirim.reload.created_at, @percakapan.reload.last_message_at
  end

  # --- real-time ---
  test "pesan baru disiarkan sekali ke stream percakapannya" do
    assert_turbo_stream_broadcasts @percakapan, count: 1 do
      pesan.save!
    end
  end

  test "siaran menambahkan gelembung ke daftar messages" do
    siaran = capture_turbo_stream_broadcasts(@percakapan) { pesan(body: "Halo siaran").save! }

    assert_equal "append", siaran.first["action"]
    assert_equal "messages", siaran.first["target"]
    assert_includes siaran.first.to_html, "Halo siaran"
  end

  test "pesan di percakapan lain tidak disiarkan ke percakapan ini" do
    percakapan_lain = Conversation.untuk(@lain)

    assert_no_turbo_stream_broadcasts @percakapan do
      percakapan_lain.messages.create!(user: @lain, body: "rahasia")
    end
  end

  test "pesan yang gagal disimpan tidak disiarkan" do
    assert_no_turbo_stream_broadcasts @percakapan do
      pesan(body: "   ").save
    end
  end

  test "isi script di dalam siaran tetap berupa teks" do
    siaran = capture_turbo_stream_broadcasts(@percakapan) { pesan(body: "<script>alert(1)</script>").save! }
    html = siaran.first.to_html

    assert_includes html, "&lt;script&gt;"
    assert_not_includes html, "<script>"
  end

  test "siaran yang gagal tidak menggagalkan penyimpanan pesan" do
    # tiru Redis mati: setiap siaran melempar error koneksi
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }
    kirim = pesan

    assert_nothing_raised { kirim.save! }
    assert kirim.persisted?
    assert_not_nil @percakapan.reload.last_message_at
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end

  test "alasan penolakan berbahasa Indonesia" do
    kosong = pesan(body: "  ")
    panjang = pesan(body: "a" * 1001)
    kosong.valid?
    panjang.valid?

    assert_includes kosong.errors.full_messages, "Pesan atau foto harus diisi"
    assert_includes panjang.errors.full_messages, "Pesan maksimal 1000 karakter"
  end

  test "baris baru dari browser (CRLF) dihitung satu karakter" do
    # textarea menghitung baris baru sebagai 1, tetapi browser mengirimnya sebagai \r\n
    kirim = pesan(body: ("a" * 495) + ("\r\n" * 10) + ("b" * 495))

    assert kirim.save, kirim.errors.full_messages.to_sentence
    assert_not_includes kirim.body, "\r"
  end

  # --- lampiran foto ---
  test "sah dengan foto saja tanpa teks" do
    kirim = pesan(body: "", foto: berkas_foto)

    assert kirim.valid?, kirim.errors.full_messages.to_sentence
    kirim.save!
    assert kirim.reload.photo.attached?
    assert_equal "", kirim.body
  end

  test "sah dengan foto dan teks" do
    assert pesan(body: "Ini bukti transfernya", foto: berkas_foto).valid?
  end

  test "teks nil dengan foto tersimpan sebagai string kosong" do
    kirim = pesan(body: nil, foto: berkas_foto)

    kirim.save!
    assert_equal "", kirim.reload.body
  end

  test "tanpa teks dan tanpa foto ditolak dengan alasan yang jelas" do
    kirim = pesan(body: "   ")

    assert_not kirim.valid?
    assert_includes kirim.errors.full_messages, "Pesan atau foto harus diisi"
  end

  test "teks lebih dari 1000 karakter tetap ditolak walau ada foto" do
    kirim = pesan(body: "a" * 1001, foto: berkas_foto)

    assert_not kirim.valid?
    assert_includes kirim.errors.full_messages, "Pesan maksimal 1000 karakter"
  end

  test "GIF dan SVG ditolak" do
    {
      "image/gif" => "g.gif",
      "image/svg+xml" => "s.svg",
      "application/pdf" => "d.pdf"
    }.each do |tipe, nama|
      kirim = pesan(foto: berkas_foto(tipe: tipe, nama: nama, identify: false))

      assert_not kirim.valid?, "#{tipe} seharusnya ditolak"
      assert_includes kirim.errors.full_messages, "Foto harus berformat JPG, PNG, atau WebP"
    end
  end

  test "JPG dan WebP diterima" do
    assert pesan(foto: berkas_foto(tipe: "image/jpeg", nama: "a.jpg", identify: false)).valid?
    assert pesan(foto: berkas_foto(tipe: "image/webp", nama: "a.webp", identify: false)).valid?
  end

  test "foto lebih dari 5 MB ditolak, tepat 5 MB diterima" do
    besar = pesan(foto: berkas_foto(isi: "a" * (5.megabytes + 1), identify: false))
    pas = pesan(foto: berkas_foto(isi: "a" * 5.megabytes, identify: false))

    assert_not besar.valid?
    assert_includes besar.errors.full_messages, "Foto maksimal 5 MB"
    assert pas.valid?, pas.errors.full_messages.to_sentence
  end

  test "foto punya varian small yang bisa dibuat" do
    kirim = pesan(body: "", foto: berkas_foto)
    kirim.save!

    assert_not_empty kirim.photo.variant(:small).processed.download
  end
end
