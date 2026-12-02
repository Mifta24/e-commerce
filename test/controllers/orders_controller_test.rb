require "test_helper"

class OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @charge = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
    sign_in_as @user
  end

  test "pelanggan bisa membatalkan pesanan yang pembayaran online-nya masih menunggu" do
    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan dibatalkan.", flash[:notice]
    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
    assert_equal 4, @produk.reload.stock
  end

  test "halaman pesanan dengan pembayaran waiting menawarkan tombol batalkan pesanan" do
    get order_path(@order)

    assert_select "button, input[type=submit]", text: /Batalkan pesanan/
  end

  test "pesanan yang bukti transfernya sedang diperiksa admin tidak bisa dibatalkan pelanggan" do
    @payment.update_columns(channel: Payment.channels[:manual], status: Payment.statuses[:submitted])

    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.pending?
  end

  test "pesanan yang sudah lunas tidak bisa dibatalkan pelanggan" do
    @payment.settle!

    patch cancel_order_path(@order)

    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.paid?
  end

  test "pesanan milik orang lain tidak ditemukan" do
    sign_out
    sign_in_as @lain

    patch cancel_order_path(@order)

    assert_response :not_found
    assert @order.reload.pending?
  end

  # ---- pelanggan melihat status pengembalian dana (tahap 5) ----

  def refund_dengan(status)
    @order.update!(status: :canceled)
    @payment.update_columns(status: Payment.statuses[:canceled]) # lepaskan indeks 'satu pembayaran aktif'
    payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                      external_id: "ch_refund", paid_at: Time.current)
    Refund.request!(payment: payment, reason: "Pesanan dibatalkan").tap { |r| r.update!(status: status) }
  end

  test "pelanggan melihat refund yang sedang diproses" do
    refund_dengan(:requested)

    get order_path(@order)

    assert_select "body", text: /Pengembalian dana/
    assert_select "body", text: /sedang diproses/
  end

  test "pelanggan melihat refund yang berhasil" do
    refund_dengan(:succeeded)

    get order_path(@order)

    assert_select "body", text: /sudah dikembalikan/
  end

  test "pelanggan melihat refund yang gagal tanpa detail teknis" do
    refund_dengan(:failed)

    get order_path(@order)

    assert_select "body", text: /admin akan menanganinya/
  end

  test "pesanan tanpa refund tidak menampilkan keterangan pengembalian dana" do
    get order_path(@order)

    assert_no_match(/Pengembalian dana/, response.body)
  end

  # ---- tombol "Pesanan Diterima" (retur tahap 1) ----

  def buat_pesanan_dikirim(user: @user)
    buat_pesanan(user: user, produk: @produk, status: :shipped).tap do |pesanan|
      pesanan.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    end
  end

  test "pelanggan menyelesaikan pesanan yang sudah dikirim" do
    dikirim = buat_pesanan_dikirim

    patch receive_order_path(dikirim)

    assert_redirected_to order_path(dikirim)
    assert_equal "Pesanan diterima. Terima kasih!", flash[:notice]
    assert dikirim.reload.completed?
    assert_not_nil dikirim.completed_at
  end

  test "menekan dua kali tidak error dan tidak mengubah waktu" do
    dikirim = buat_pesanan_dikirim

    patch receive_order_path(dikirim)
    pertama = dikirim.reload.completed_at

    patch receive_order_path(dikirim)

    assert_redirected_to order_path(dikirim)
    assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert]
    assert_equal pertama, dikirim.reload.completed_at
  end

  test "pesanan milik orang lain tidak bisa diselesaikan" do
    dikirim = buat_pesanan_dikirim
    sign_out
    sign_in_as @lain

    patch receive_order_path(dikirim)

    assert_response :not_found
    assert dikirim.reload.shipped?
    assert_nil dikirim.completed_at
  end

  test "pesanan yang belum dikirim tidak bisa diselesaikan" do
    lunas = buat_pesanan(user: @user, produk: @produk, status: :paid)

    patch receive_order_path(lunas)

    assert_redirected_to order_path(lunas)
    assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert]
    assert lunas.reload.paid?
    assert_nil lunas.completed_at
  end

  test "tanpa login diarahkan ke halaman login" do
    dikirim = buat_pesanan_dikirim
    sign_out

    patch receive_order_path(dikirim)

    assert_redirected_to new_session_path
    assert dikirim.reload.shipped?
  end

  test "halaman pesanan shipped menampilkan tombol Pesanan Diterima" do
    dikirim = buat_pesanan_dikirim

    get order_path(dikirim)

    assert_select "form[action=?]", receive_order_path(dikirim)
    assert_select "button, input[type=submit]", text: /Pesanan Diterima/
  end

  test "halaman pesanan paid dan completed tidak menampilkan tombol Pesanan Diterima" do
    lunas   = buat_pesanan(user: @user, produk: @produk, status: :paid)
    selesai = buat_pesanan(user: @user, produk: @produk, status: :completed)

    [ lunas, selesai ].each do |pesanan|
      get order_path(pesanan)

      assert_select "button, input[type=submit]", text: /Pesanan Diterima/, count: 0
    end
  end

  test "halaman pesanan completed menampilkan tanggal diterima" do
    selesai = buat_pesanan_dikirim
    selesai.receive
    selesai.update_columns(completed_at: Time.zone.local(2026, 11, 20, 10, 0))

    get order_path(selesai)

    assert_select "body", text: /Diterima:? 20-11-2026/
  end

  test "pesanan completed lama tanpa completed_at tidak membuat halaman error" do
    selesai = buat_pesanan(user: @user, produk: @produk, status: :completed)

    get order_path(selesai)

    assert_response :success
    assert_no_match(/Diterima/, response.body)
  end

  # ---- pengajuan retur di halaman pesanan (retur tahap 2) ----

  test "pesanan yang memenuhi syarat menampilkan tautan Ajukan Pengembalian" do
    selesai = buat_pesanan_selesai

    get order_path(selesai)

    assert_select "a[href=?]", new_order_return_request_path(selesai), text: /Ajukan Pengembalian/
  end

  test "tautan Ajukan Pengembalian tidak muncul bila belum memenuhi syarat" do
    dikirim = buat_pesanan_dikirim
    lama    = buat_pesanan_selesai(completed_at: 8.days.ago)
    sudah   = buat_pesanan_selesai.tap { |pesanan| buat_permintaan_retur(pesanan) }

    [ dikirim, lama, sudah ].each do |pesanan|
      get order_path(pesanan)

      assert_select "a[href=?]", new_order_return_request_path(pesanan), count: 0
    end
  end

  test "pesanan dengan permintaan retur menampilkan bagian Pengembalian barang" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).update!(description: "Layar pecah di sudut")

    get order_path(selesai)

    assert_select "h2", text: /Pengembalian barang/
    assert_select "body", text: /Menunggu persetujuan admin\./
    assert_select "body", text: /Barang rusak/
    assert_select "body", text: /Layar pecah di sudut/
  end

  test "catatan internal admin tidak pernah tampil ke pelanggan" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).update_columns(internal_note: "RAHASIA-INTERNAL-ADMIN")

    get order_path(selesai)

    assert_response :success
    assert_no_match(/RAHASIA-INTERNAL-ADMIN/, response.body)
  end

  test "pesanan tanpa permintaan retur tidak menampilkan bagian Pengembalian barang" do
    selesai = buat_pesanan_selesai

    get order_path(selesai)

    assert_select "h2", text: /Pengembalian barang/, count: 0
  end

  test "permintaan retur yang dibatalkan tidak ditampilkan dan tautan ajukan muncul lagi" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai, status: :canceled)

    get order_path(selesai)

    assert_select "h2", text: /Pengembalian barang/, count: 0
    assert_select "a[href=?]", new_order_return_request_path(selesai)
  end

  # ---- keputusan admin dan pembatalan di halaman pesanan (retur tahap 3) ----

  def ada_tombol_batal_retur?(pesanan)
    css_select("form[action='#{cancel_order_return_request_path(pesanan)}']").any? &&
      css_select("button, input[type=submit]").any? { |el| el.text.to_s.include?("Batalkan permintaan") || el["value"].to_s.include?("Batalkan permintaan") }
  end

  test "permintaan requested menampilkan tombol Batalkan permintaan" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai)

    get order_path(selesai)

    assert ada_tombol_batal_retur?(selesai)
    assert_select "body", text: /Menunggu persetujuan/
  end

  test "permintaan approved menampilkan tombol Batalkan permintaan" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).approve

    get order_path(selesai)

    assert ada_tombol_batal_retur?(selesai)
  end

  test "permintaan rejected tidak menampilkan tombol Batalkan permintaan" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).reject(admin_note: "Foto tidak jelas")

    get order_path(selesai)

    assert_not ada_tombol_batal_retur?(selesai)
  end

  test "permintaan disetujui menampilkan batas kirim balik dan catatan toko" do
    selesai = buat_pesanan_selesai
    retur   = buat_permintaan_retur(selesai)
    retur.approve(admin_note: "Kirim ke gudang Bandung")

    get order_path(selesai)

    batas = retur.reload.ship_back_deadline.strftime("%d-%m-%Y %H:%M")
    assert_select "body", text: /Permintaan disetujui\. Kirim barang kembali sebelum #{Regexp.escape(batas)}\./
    assert_select "body", text: /Catatan toko/
    assert_select "body", text: /Kirim ke gudang Bandung/
    assert_select "body", text: /Disetujui/
  end

  test "permintaan ditolak menampilkan alasan penolakan dan tidak menawarkan pengajuan ulang" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).reject(admin_note: "Foto tidak menunjukkan kerusakan")

    get order_path(selesai)

    assert_select "body", text: /Permintaan ditolak\./
    assert_select "body", text: /Foto tidak menunjukkan kerusakan/
    assert_select "a[href=?]", new_order_return_request_path(selesai), count: 0
  end

  test "permintaan tanpa catatan admin tidak menampilkan label Catatan toko" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).approve

    get order_path(selesai)

    assert_no_match(/Catatan toko/, response.body)
  end

  test "catatan internal tidak bocor setelah disetujui maupun ditolak" do
    setuju = buat_pesanan_selesai
    buat_permintaan_retur(setuju).approve(admin_note: "Silakan kirim", internal_note: "RAHASIA-SETUJU-ADMIN")
    tolak = buat_pesanan_selesai
    buat_permintaan_retur(tolak).reject(admin_note: "Ditolak", internal_note: "RAHASIA-TOLAK-ADMIN")

    [ setuju, tolak ].each do |pesanan|
      get order_path(pesanan)

      assert_response :success
      assert_no_match(/RAHASIA-/, response.body)
    end
  end

  # ---- resi kirim balik di halaman pesanan (retur tahap 4) ----

  # tombol bisa berupa <button>teks</button> atau <input type=submit value="teks">
  def ada_tombol?(teks)
    css_select("button, input[type=submit]").any? { |el| el.text.to_s.include?(teks) || el["value"].to_s.include?(teks) }
  end

  def ada_form_resi?(pesanan)
    css_select("form[action='#{ship_back_order_return_request_path(pesanan)}']").any?
  end

  test "permintaan approved menampilkan form resi dengan semua kurir" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai).approve

    get order_path(selesai)

    assert ada_form_resi?(selesai)
    Order::COURIERS.each { |kurir| assert_select "select[name=return_courier] option[value=?]", kurir }
    assert_select "input[name=return_tracking_number]"
    assert ada_tombol?("Kirim resi"), "tombol Kirim resi harus ada"
  end

  test "permintaan requested tidak menampilkan form resi" do
    selesai = buat_pesanan_selesai
    buat_permintaan_retur(selesai)

    get order_path(selesai)

    assert_not ada_form_resi?(selesai)
  end

  test "permintaan shipped_back menampilkan kurir dan resi tanpa form dan tanpa tombol batal" do
    selesai = buat_pesanan_selesai
    retur = buat_permintaan_retur(selesai)
    retur.approve
    retur.ship_back(courier: "SiCepat", tracking_number: "SCP998877")

    get order_path(selesai)

    assert_select "body", text: /Barang sedang dikirim balik\. Menunggu toko memeriksa\./
    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP998877/
    assert_not ada_form_resi?(selesai)
    assert_not ada_tombol_batal_retur?(selesai)
  end

  # ---- status akhir pemeriksaan di halaman pelanggan (retur tahap 5) ----

  def pastikan_tanpa_aksi_pelanggan(pesanan)
    assert_not ada_tombol_batal_retur?(pesanan), "tombol Batalkan permintaan tidak boleh ada"
    assert_not ada_form_resi?(pesanan), "form resi tidak boleh ada"
    assert_select "a[href=?]", new_order_return_request_path(pesanan), count: 0
  end

  test "barang layak: pelanggan melihat dana dikembalikan, catatan toko, dan bagian Pengembalian dana" do
    pesanan = buat_pesanan_selesai
    buat_retur_dikirim_balik(pesanan).accept(admin_note: "Barang dalam kondisi baik")

    get order_path(pesanan)

    assert_select "body", text: /Barang diterima\. Dana dikembalikan lewat refund\./
    assert_select "body", text: /Catatan toko/
    assert_select "body", text: /Barang dalam kondisi baik/
    assert_select "h2", text: /Pengembalian dana/
    pastikan_tanpa_aksi_pelanggan(pesanan)
  end

  test "barang tidak layak: pelanggan diberi tahu barang diperiksa dan tidak layak, bukan tidak sampai" do
    pesanan = buat_pesanan_selesai
    buat_retur_dikirim_balik(pesanan).reject_item(admin_note: "Layar retak karena jatuh")

    get order_path(pesanan)

    assert_select "body", text: /Barang sudah diperiksa dan dinyatakan tidak layak\./
    assert_select "body", text: /Layar retak karena jatuh/
    assert_no_match(/tidak sampai/i, response.body)
    assert_no_match(/Dana dikembalikan/, response.body)
    pastikan_tanpa_aksi_pelanggan(pesanan)
  end

  test "barang tidak sampai: pelanggan diberi tahu paket tidak tiba, tanpa kata diperiksa atau tidak layak" do
    pesanan = buat_pesanan_selesai
    buat_retur_dikirim_balik(pesanan).mark_not_received(admin_note: "Paket tidak pernah tiba di gudang")

    get order_path(pesanan)

    assert_select "body", text: /Barang tidak sampai ke toko\./
    assert_select "body", text: /Paket tidak pernah tiba di gudang/
    assert_no_match(/diperiksa/i, response.body)
    assert_no_match(/tidak layak/i, response.body)
    assert_no_match(/Dana dikembalikan/, response.body)
    pastikan_tanpa_aksi_pelanggan(pesanan)
  end

  test "catatan internal tidak bocor pada ketiga status akhir pemeriksaan" do
    { accept: "RAHASIA-LAYAK", reject_item: "RAHASIA-TIDAK-LAYAK", mark_not_received: "RAHASIA-TIDAK-SAMPAI" }.each do |keputusan, rahasia|
      pesanan = buat_pesanan_selesai
      buat_retur_dikirim_balik(pesanan).public_send(keputusan, admin_note: "Catatan untuk pelanggan", internal_note: rahasia)

      get order_path(pesanan)

      assert_response :success
      assert_no_match(/#{rahasia}/, response.body, "catatan internal #{keputusan} bocor")
    end
  end

  # ---- permintaan retur yang kedaluwarsa (retur tahap 6) ----

  test "permintaan kedaluwarsa menampilkan teksnya tanpa tombol aksi dan tanpa tautan ajukan ulang" do
    pesanan = buat_pesanan_selesai
    retur = buat_permintaan_retur(pesanan)
    retur.approve(admin_note: "Silakan kirim", internal_note: "RAHASIA-KEDALUWARSA")
    travel_to(retur.reload.ship_back_deadline + 1.hour) { retur.expire }

    get order_path(pesanan)

    assert_response :success
    assert_select "body", text: /Permintaan kedaluwarsa karena barang tidak dikirim balik sebelum batas waktu\./
    assert_select "body", text: /Kedaluwarsa/
    assert_not ada_tombol_batal_retur?(pesanan)
    assert_not ada_form_resi?(pesanan)
    assert_select "a[href=?]", new_order_return_request_path(pesanan), count: 0
    assert_no_match(/RAHASIA-KEDALUWARSA/, response.body)
  end
end
