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

  def pesan(body: "Halo", user: @pembeli, context: nil)
    @percakapan.messages.new(body: body, user: user, context: context)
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
end
