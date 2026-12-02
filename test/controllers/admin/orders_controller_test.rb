require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin  = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    sign_in_as @admin
  end

  test "admin melihat pembayaran gateway tanpa error" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_abc123")

    get admin_order_path(@order)

    assert_response :success
    assert_select "p", text: /Bayar online/
    assert_select "p", text: /ch_abc123/
  end

  test "admin melihat riwayat callback milik pesanan itu saja" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_abc123")
    WebhookEvent.create!(provider: "fake", event_id: "evt_1", event_type: "payment.paid",
                         payment_external_id: "ch_abc123", payload: "{}", outcome: :applied, processed_at: Time.current)
    WebhookEvent.create!(provider: "fake", event_id: "evt_2", event_type: "payment.expired",
                         payment_external_id: "ch_milik_pesanan_lain", payload: "{}", outcome: :ignored, processed_at: Time.current)

    get admin_order_path(@order)

    assert_response :success
    assert_select "h2", text: /Riwayat callback/
    assert_select "td", text: /payment\.paid/
    assert_select "td", text: /applied/
    assert_select "td", text: /payment\.expired/, count: 0
  end

  test "pesanan tanpa callback menampilkan keterangan kosong, bukan error" do
    get admin_order_path(@order)

    assert_response :success
    assert_select "body", text: /Belum ada callback/
  end

  # ---- refund (tahap 5) ----

  def siapkan_refund(channel:, status: :requested)
    @order.update!(status: :canceled)
    payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                      external_id: "ch_abc123", paid_at: Time.current)
    payment.update_columns(channel: Payment.channels[channel])
    Refund.request!(payment: payment, reason: "Pesanan dibatalkan").tap { |r| r.update!(status: status) }
  end

  test "admin melihat refund pesanan dan tombol tandai selesai untuk refund manual yang menunggu" do
    refund = siapkan_refund(channel: :manual)

    get admin_order_path(@order)

    assert_select "h2", text: /Pengembalian dana/
    assert_select "body", text: /Rp10\.000/
    assert_select "form[action=?]", complete_admin_refund_path(refund)
  end

  test "admin melihat tombol ulangi untuk refund yang gagal" do
    refund = siapkan_refund(channel: :gateway, status: :failed)

    get admin_order_path(@order)

    assert_select "form[action=?]", retry_admin_refund_path(refund)
  end

  test "pesanan tanpa refund tidak menampilkan bagian pengembalian dana" do
    get admin_order_path(@order)

    assert_select "h2", text: /Pengembalian dana/, count: 0
  end

  # ---- retur (tahap 3) ----

  def siapkan_retur(status: :requested)
    pesanan = buat_pesanan_selesai(user: @user, produk: @produk)
    retur   = buat_permintaan_retur(pesanan, status: status)
    retur.update_columns(description: "Layar pecah di sudut", internal_note: "Catatan rahasia admin")
    retur.photos.attach(io: StringIO.new("y"), filename: "b.png", content_type: "image/png", identify: false)
    [ pesanan, retur ]
  end

  def ada_aksi?(path)
    css_select("form[action='#{path}'], [formaction='#{path}']").any?
  end

  test "admin melihat bagian Retur dengan alasan, deskripsi, foto, dan catatan internal" do
    pesanan, retur = siapkan_retur

    get admin_order_path(pesanan)

    assert_response :success
    assert_select "h2", text: /Retur/
    assert_select "body", text: /Barang rusak/
    assert_select "body", text: /Layar pecah di sudut/
    assert_select "body", text: /Catatan rahasia admin/
    assert_select "body", text: /Menunggu persetujuan/
    assert_select "a[href*='active_storage']", count: 2
    assert_equal 2, retur.reload.photos.count, "tes menyiapkan dua foto"
  end

  test "tombol Setujui dan Tolak muncul untuk permintaan requested" do
    pesanan, retur = siapkan_retur

    get admin_order_path(pesanan)

    assert ada_aksi?(approve_admin_return_request_path(retur))
    assert ada_aksi?(reject_admin_return_request_path(retur))
    assert_select "textarea[name=admin_note], input[name=admin_note]"
    assert_select "textarea[name=internal_note], input[name=internal_note]"
  end

  test "tombol Setujui dan Tolak tidak muncul untuk status selain requested" do
    (ReturnRequest.statuses.keys - [ "requested" ]).each do |status|
      pesanan, retur = siapkan_retur(status: status.to_sym)

      get admin_order_path(pesanan)

      assert_response :success
      assert_not ada_aksi?(approve_admin_return_request_path(retur)), "approve tidak boleh tampil untuk #{status}"
      assert_not ada_aksi?(reject_admin_return_request_path(retur)), "reject tidak boleh tampil untuk #{status}"
    end
  end

  test "permintaan disetujui menampilkan batas kirim balik" do
    pesanan, retur = siapkan_retur
    retur.approve(admin_note: "Silakan kirim")

    get admin_order_path(pesanan)

    assert_select "body", text: /Disetujui/
    assert_select "body", text: /#{retur.reload.ship_back_deadline.strftime("%d-%m-%Y %H:%M")}/
    assert_select "body", text: /Silakan kirim/
  end

  test "pesanan tanpa permintaan tidak menampilkan bagian Retur" do
    get admin_order_path(@order)

    assert_select "h2", text: /Retur/, count: 0
  end

  test "permintaan yang dibatalkan tetap tampil di riwayat admin dengan badge Dibatalkan" do
    pesanan, = siapkan_retur(status: :canceled)

    get admin_order_path(pesanan)

    assert_select "h2", text: /Retur/
    assert_select "body", text: /Dibatalkan/
  end

  # ---- pemeriksaan barang di halaman admin (tahap 5) ----

  def siapkan_retur_dikirim
    pesanan = buat_pesanan_selesai(user: @user, produk: @produk)
    [ pesanan, buat_retur_dikirim_balik(pesanan) ]
  end

  def path_pemeriksaan(retur)
    [ accept_admin_return_request_path(retur), reject_item_admin_return_request_path(retur), not_received_admin_return_request_path(retur) ]
  end

  test "permintaan shipped_back menampilkan kurir, resi, dan tiga tombol pemeriksaan" do
    pesanan, retur = siapkan_retur_dikirim

    get admin_order_path(pesanan)

    assert_response :success
    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP12345/
    path_pemeriksaan(retur).each { |path| assert ada_aksi?(path), "aksi #{path} harus ada" }
    assert_select "textarea[name=admin_note], input[name=admin_note]"
    assert_select "textarea[name=internal_note], input[name=internal_note]"
  end

  test "tombol pemeriksaan tidak muncul untuk status selain shipped_back" do
    (ReturnRequest.statuses.keys - [ "shipped_back" ]).each do |status|
      pesanan, retur = siapkan_retur(status: status.to_sym)

      get admin_order_path(pesanan)

      assert_response :success
      path_pemeriksaan(retur).each { |path| assert_not ada_aksi?(path), "#{path} tidak boleh tampil untuk #{status}" }
    end
  end

  test "kurir, resi, dan catatan tetap tampil setelah permintaan diputuskan" do
    pesanan, retur = siapkan_retur_dikirim
    retur.accept(admin_note: "Barang layak", internal_note: "Kondisi mulus")

    get admin_order_path(pesanan)

    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP12345/
    assert_select "body", text: /Barang layak/
    assert_select "body", text: /Kondisi mulus/
    assert_select "body", text: /Diterima, dana dikembalikan/
    path_pemeriksaan(retur).each { |path| assert_not ada_aksi?(path) }
  end
end
