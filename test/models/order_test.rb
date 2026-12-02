require "test_helper"

class OrderTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  # pembayaran gateway yang sedang menunggu, lengkap dengan tagihannya di gateway tiruan
  def buat_tagihan_waiting
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
  end

  test "cancel membatalkan pembayaran waiting dan tagihannya di gateway" do
    buat_tagihan_waiting

    assert @order.cancel

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
  end

  test "cancel mengembalikan stok produk" do
    buat_tagihan_waiting

    @order.cancel

    assert_equal 4, @produk.reload.stock
  end

  test "cancel tetap berhasil walau gateway gagal membatalkan tagihan" do
    buat_tagihan_waiting
    gateway_mati = Class.new do
      def cancel_charge(*)
        raise Gateway::Error, "gateway mati"
      end
    end.new

    assert @order.cancel(gateway: gateway_mati)

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.unpaid?, "tagihan di gateway tetap ada; ditangani lewat refund bila nanti dibayar"
  end

  test "cancel pesanan tanpa pembayaran gateway tidak memanggil gateway sama sekali" do
    gateway_tidak_boleh_dipanggil = Class.new do
      def cancel_charge(*)
        raise "tidak boleh dipanggil"
      end
    end.new

    assert @order.cancel(gateway: gateway_tidak_boleh_dipanggil)
    assert @order.reload.canceled?
  end

  test "cancelable_by_customer? benar untuk pesanan baru dan pesanan dengan pembayaran waiting" do
    assert @order.cancelable_by_customer?

    buat_tagihan_waiting
    assert @order.reload.cancelable_by_customer?
  end

  test "cancelable_by_customer? salah untuk pembayaran yang sedang diverifikasi admin dan pesanan yang sudah lunas" do
    buat_tagihan_waiting
    @payment.update_columns(status: Payment.statuses[:submitted]) # bukti transfer menunggu admin
    assert_not @order.reload.cancelable_by_customer?

    @payment.update_columns(status: Payment.statuses[:confirmed])
    @order.update!(status: :paid)
    assert_not @order.reload.cancelable_by_customer?
  end

  # ---- refund saat pesanan lunas dibatalkan (tahap 5) ----

  def lunasi_dengan(channel)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @charge.pay!
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: @charge.external_id, paid_at: Time.current)
    @payment.update_columns(channel: Payment.channels[channel])
    @order.update!(status: :paid)
  end

  test "membatalkan pesanan lunas lewat gateway membuat refund dan menjadwalkan pengirimannya" do
    lunasi_dengan(:gateway)

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      assert @order.cancel
    end

    refund = @payment.refunds.last
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal "Pesanan dibatalkan", refund.reason
    assert @order.reload.canceled?
  end

  test "membatalkan pesanan lunas lewat transfer manual membuat refund tanpa menghubungi gateway" do
    lunasi_dengan(:manual)

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert @order.cancel
    end

    assert @payment.refunds.last.requested?
  end

  test "membatalkan pesanan yang belum lunas tidak membuat refund" do
    buat_tagihan_waiting

    assert_no_difference -> { Refund.count } do
      @order.cancel
    end
  end

  test "membatalkan dua kali tidak membuat refund kedua" do
    lunasi_dengan(:gateway)
    @order.cancel

    assert_no_difference -> { Refund.count } do
      assert_not @order.cancel
    end
  end

  # ---- pesanan diterima (retur tahap 1) ----

  def buat_pesanan_dikirim
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    @order
  end

  test "receive menyelesaikan pesanan shipped dan mencatat waktu selesai" do
    buat_pesanan_dikirim

    assert @order.receive

    assert @order.reload.completed?
    assert_in_delta Time.current, @order.completed_at, 5.seconds
  end

  test "receive tidak berlaku untuk status selain shipped" do
    %i[pending paid canceled].each do |status|
      @order.update!(status: status)

      assert_not @order.receive, "receive harus false untuk status #{status}"

      assert_equal status.to_s, @order.reload.status
      assert_nil @order.completed_at
    end
  end

  test "receive dua kali: yang kedua false dan completed_at tidak berubah" do
    buat_pesanan_dikirim
    @order.receive
    pertama = @order.reload.completed_at

    assert_not @order.receive

    assert_equal pertama, @order.reload.completed_at
  end

  test "complete oleh admin mengisi completed_at" do
    buat_pesanan_dikirim

    assert @order.complete

    assert @order.reload.completed?
    assert_in_delta Time.current, @order.completed_at, 5.seconds
  end

  test "complete setelah receive ditolak dan tidak mengubah completed_at" do
    buat_pesanan_dikirim
    @order.receive
    pertama = @order.reload.completed_at

    assert_not @order.complete

    assert_equal pertama, @order.reload.completed_at
  end

  test "complete tidak berlaku untuk pesanan yang belum dikirim" do
    @order.update!(status: :paid)

    assert_not @order.complete

    assert @order.reload.paid?
    assert_nil @order.completed_at
  end

  test "pelanggan yang sudah menerima barang boleh menilai produk" do
    buat_pesanan_dikirim
    assert_not @user.sudah_membeli?(@produk)

    @order.receive

    assert @user.sudah_membeli?(@produk)
  end

  # ---- penyelesaian otomatis (retur tahap 1) ----

  test "auto_completable memuat pesanan shipped yang dikirim lebih dari batas hari" do
    lewat = buat_pesanan_dikirim
    lewat.update_columns(shipped_at: 8.days.ago)

    assert_includes Order.auto_completable, lewat
  end

  test "auto_completable tidak memuat pesanan shipped yang belum lewat batas" do
    belum = buat_pesanan_dikirim
    belum.update_columns(shipped_at: 6.days.ago)

    assert_not_includes Order.auto_completable, belum
  end

  test "auto_completable tidak memuat pesanan shipped tanpa shipped_at" do
    @order.update_columns(status: Order.statuses[:shipped], shipped_at: nil)

    assert_not_includes Order.auto_completable, @order
  end

  test "auto_completable tidak memuat pesanan paid dan completed" do
    [ :paid, :completed ].each do |status|
      pesanan = buat_pesanan(user: @user, produk: @produk, status: status)
      pesanan.update_columns(shipped_at: 30.days.ago)

      assert_not_includes Order.auto_completable, pesanan, "status #{status} tidak boleh ikut"
    end
  end

  # ---- syarat mengajukan retur (retur tahap 2) ----

  test "return_blocker nil untuk pesanan completed, lunas, dalam batas waktu" do
    assert_nil buat_pesanan_selesai.return_blocker
  end

  test "return_blocker menolak pesanan yang belum diterima" do
    %i[pending paid canceled].each do |status|
      @order.update!(status: status)
      assert_equal "Pesanan belum diterima.", @order.return_blocker, "status #{status}"
    end

    buat_pesanan_dikirim
    assert_equal "Pesanan belum diterima.", @order.return_blocker
  end

  test "return_blocker menolak pesanan completed lama yang completed_at-nya kosong" do
    pesanan = buat_pesanan_selesai
    pesanan.update_columns(completed_at: nil)

    assert_equal "Pesanan belum diterima.", pesanan.return_blocker
  end

  test "return_blocker menolak pesanan yang lewat batas waktu" do
    pesanan = buat_pesanan_selesai(completed_at: 8.days.ago)

    assert_equal "Batas pengajuan pengembalian sudah lewat.", pesanan.return_blocker
  end

  test "batas waktu: sampai tepat 7 hari boleh, sedetik sesudahnya ditolak" do
    diterima = Time.zone.local(2026, 11, 1, 10, 0, 0)
    pesanan  = buat_pesanan_selesai(completed_at: diterima)

    travel_to(diterima + 7.days - 1.second) { assert_nil pesanan.return_blocker }
    travel_to(diterima + 7.days) { assert_nil pesanan.return_blocker } # tepat 7 hari masih boleh
    travel_to(diterima + 7.days + 1.second) do
      assert_equal "Batas pengajuan pengembalian sudah lewat.", pesanan.return_blocker
    end
  end

  test "return_blocker menolak pesanan tanpa pembayaran yang lunas" do
    pesanan = buat_pesanan(user: @user, produk: @produk, status: :completed)
    pesanan.update!(completed_at: 1.day.ago)

    assert_equal "Pesanan ini tidak punya pembayaran yang lunas.", pesanan.return_blocker
  end

  test "return_blocker menolak bila dana sudah atau sedang dikembalikan" do
    %i[requested succeeded].each do |status|
      pesanan = buat_pesanan_selesai
      Refund.request!(payment: pesanan.payments.confirmed.first, reason: "Uji").update!(status: status)

      assert_equal "Dana pesanan ini sudah dikembalikan atau sedang diproses.", pesanan.return_blocker,
                   "refund #{status} harus memblokir"
    end
  end

  test "refund failed tidak memblokir pengajuan" do
    pesanan = buat_pesanan_selesai
    Refund.request!(payment: pesanan.payments.confirmed.first, reason: "Uji").update!(status: :failed)

    assert_nil pesanan.return_blocker
  end

  test "return_blocker menolak pesanan yang sudah punya permintaan" do
    pesanan = buat_pesanan_selesai
    buat_permintaan_retur(pesanan)

    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", pesanan.return_blocker
  end

  test "permintaan yang dibatalkan tidak memblokir pengajuan baru" do
    pesanan = buat_pesanan_selesai
    buat_permintaan_retur(pesanan, status: :canceled)

    assert_nil pesanan.return_blocker
  end

  test "return_blocker melaporkan syarat pertama yang gagal sesuai urutan" do
    pesanan = buat_pesanan(user: @user, produk: @produk, status: :paid) # belum diterima dan belum lunas

    assert_equal "Pesanan belum diterima.", pesanan.return_blocker
  end

  # ---- laporan penjualan mengecualikan pesanan yang direfund (retur tahap 5, Task 3) ----

  test "laku memuat pesanan paid, shipped, dan completed yang tidak direfund" do
    %i[paid shipped completed].each do |status|
      pesanan = buat_pesanan_selesai
      pesanan.update_columns(status: Order.statuses[status])

      assert_includes Order.laku, pesanan, "status #{status} harus terhitung"
    end
  end

  test "laku tidak memuat pesanan dengan refund requested" do
    pesanan = buat_pesanan_selesai
    buat_refund(pesanan, status: :requested)

    assert_not_includes Order.laku, pesanan
  end

  test "laku tidak memuat pesanan dengan refund succeeded" do
    pesanan = buat_pesanan_selesai
    buat_refund(pesanan, status: :succeeded)

    assert_not_includes Order.laku, pesanan
  end

  test "laku tetap memuat pesanan dengan refund failed" do
    pesanan = buat_pesanan_selesai
    buat_refund(pesanan, status: :failed)

    assert_includes Order.laku, pesanan
  end

  test "pesanan dengan refund failed lalu refund requested tidak dihitung" do
    pesanan = buat_pesanan_selesai
    buat_refund(pesanan, status: :failed)
    buat_refund(pesanan, status: :requested)

    assert_not_includes Order.laku, pesanan
  end

  test "refund satu pesanan tidak mengecualikan pesanan lain" do
    direfund = buat_pesanan_selesai
    utuh     = buat_pesanan_selesai
    buat_refund(direfund)

    assert_not_includes Order.laku, direfund
    assert_includes Order.laku, utuh
  end

  test "laku tidak memuat pesanan canceled walau tanpa refund" do
    pesanan = buat_pesanan_selesai
    pesanan.update_columns(status: Order.statuses[:canceled])

    assert_not_includes Order.laku, pesanan
  end

  test "laku tetap bisa dirangkai dengan dalam_hari dan menjumlahkan total" do
    utuh     = buat_pesanan_selesai
    direfund = buat_pesanan_selesai
    direfund.update_columns(total: 70_000)
    buat_refund(direfund)

    periode = Order.laku.dalam_hari(30)

    assert_includes periode, utuh
    assert_not_includes periode, direfund
    assert_equal 10_000, periode.sum(:total)
  end

  test "penjualan_per_hari tidak menghitung pesanan yang direfund" do
    buat_pesanan_selesai
    direfund = buat_pesanan_selesai
    direfund.update_columns(total: 70_000)
    buat_refund(direfund)

    hari_ini = Order.penjualan_per_hari(7).last

    assert_equal 10_000, hari_ini[:total]
    assert_equal 1, hari_ini[:jumlah]
  end
end
