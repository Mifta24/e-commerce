require "test_helper"

class ReturnRequestsControllerTest < ActionDispatch::IntegrationTest
  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan_selesai
    sign_in_as @user
  end

  def foto(isi: PNG, tipe: "image/png", nama: "bukti.png")
    Rack::Test::UploadedFile.new(StringIO.new(isi), tipe, original_filename: nama)
  end

  def ajukan(order = @order, **atribut)
    params = { reason: "Barang rusak", description: "Layar pecah", photos: [ foto ] }.merge(atribut)
    post order_return_request_path(order), params: { return_request: params }
  end

  # ---- formulir ----

  test "formulir tampil untuk pesanan yang memenuhi syarat" do
    get new_order_return_request_path(@order)

    assert_response :success
    assert_select "form[action=?]", order_return_request_path(@order)
    ReturnRequest::REASONS.each { |alasan| assert_select "option[value=?]", alasan }
    assert_select "input[type=file][name=?]", "return_request[photos][]"
    assert_select "textarea[name=?]", "return_request[description]"
  end

  test "formulir ditolak untuk pesanan yang lewat batas waktu" do
    lama = buat_pesanan_selesai(completed_at: 8.days.ago)

    get new_order_return_request_path(lama)

    assert_redirected_to order_path(lama)
    assert_equal "Batas pengajuan pengembalian sudah lewat.", flash[:alert]
  end

  test "formulir ditolak untuk pesanan yang belum diterima" do
    dikirim = buat_pesanan(user: @user, produk: @produk, status: :shipped)

    get new_order_return_request_path(dikirim)

    assert_redirected_to order_path(dikirim)
    assert_equal "Pesanan belum diterima.", flash[:alert]
  end

  # ---- mengajukan ----

  test "pelanggan mengajukan retur dengan foto" do
    assert_difference -> { ReturnRequest.count }, 1 do
      ajukan
    end

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin.", flash[:notice]

    permintaan = ReturnRequest.last
    assert permintaan.requested?
    assert_equal @user, permintaan.user
    assert_equal @order, permintaan.order
    assert_equal "Barang rusak", permintaan.reason
    assert_equal "Layar pecah", permintaan.description
    assert_equal 1, permintaan.photos.count
  end

  test "bisa mengirim tiga foto sekaligus" do
    assert_difference -> { ReturnRequest.count }, 1 do
      ajukan(photos: [ foto, foto(nama: "b.png"), foto(nama: "c.png") ])
    end

    assert_equal 3, ReturnRequest.last.photos.count
  end

  test "tanpa foto menampilkan error dan tidak menyimpan" do
    assert_no_difference -> { ReturnRequest.count } do
      ajukan(photos: nil)
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /minimal 1 foto/
    assert_select "form[action=?]", order_return_request_path(@order)
  end

  test "foto bukan gambar ditolak dan tidak menyimpan" do
    assert_no_difference -> { ReturnRequest.count } do
      ajukan(photos: [ foto(isi: "%PDF-1.4", tipe: "application/pdf", nama: "bukti.pdf") ])
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /harus berformat JPG, PNG, atau WebP/
  end

  test "empat foto ditolak dan tidak menyimpan" do
    assert_no_difference -> { ReturnRequest.count } do
      ajukan(photos: Array.new(4) { |i| foto(nama: "f#{i}.png") })
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /maksimal 3 foto/
  end

  test "alasan kosong ditolak, formulir tampil lagi dengan isian deskripsi tetap ada" do
    assert_no_difference -> { ReturnRequest.count } do
      ajukan(reason: "", description: "Layar pecah di sudut")
    end

    assert_response :unprocessable_entity
    assert_select "textarea", text: /Layar pecah di sudut/
  end

  test "alasan Lainnya tanpa deskripsi ditolak" do
    assert_no_difference -> { ReturnRequest.count } do
      ajukan(reason: "Lainnya", description: "")
    end

    assert_response :unprocessable_entity
  end

  test "status dan pelanggan tidak bisa diatur lewat parameter" do
    ajukan(status: "accepted", user_id: @lain.id, admin_note: "sudah disetujui", internal_note: "x")

    permintaan = ReturnRequest.last
    assert permintaan.requested?
    assert_equal @user, permintaan.user
    assert_nil permintaan.admin_note
    assert_nil permintaan.internal_note
  end

  test "pengajuan untuk pesanan yang lewat batas waktu ditolak" do
    lama = buat_pesanan_selesai(completed_at: 8.days.ago)

    assert_no_difference -> { ReturnRequest.count } do
      ajukan(lama)
    end

    assert_redirected_to order_path(lama)
    assert_equal "Batas pengajuan pengembalian sudah lewat.", flash[:alert]
  end

  test "mengirim dua kali tidak membuat dua permintaan" do
    ajukan

    assert_no_difference -> { ReturnRequest.count } do
      ajukan
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", flash[:alert]
  end

  test "setelah permintaan dibatalkan, pelanggan boleh mengajukan lagi" do
    buat_permintaan_retur(@order, status: :canceled)

    assert_difference -> { ReturnRequest.count }, 1 do
      ajukan
    end

    assert_redirected_to order_path(@order)
  end

  # ---- keamanan ----

  test "pesanan milik orang lain tidak ditemukan" do
    milik_lain = buat_pesanan_selesai(user: @lain)

    get new_order_return_request_path(milik_lain)
    assert_response :not_found

    assert_no_difference -> { ReturnRequest.count } do
      ajukan(milik_lain)
    end
    assert_response :not_found
  end

  test "tanpa login diarahkan ke halaman login" do
    sign_out

    get new_order_return_request_path(@order)
    assert_redirected_to new_session_path

    assert_no_difference -> { ReturnRequest.count } do
      ajukan
    end
    assert_redirected_to new_session_path
  end

  # ---- membatalkan permintaan (tahap 3) ----

  test "pelanggan membatalkan permintaan requested" do
    retur = buat_permintaan_retur(@order)

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian dibatalkan.", flash[:notice]
    assert retur.reload.canceled?
    assert_not_nil retur.resolved_at
  end

  test "pelanggan membatalkan permintaan yang sudah disetujui" do
    retur = buat_permintaan_retur(@order)
    retur.approve(admin_note: "Silakan kirim")

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian dibatalkan.", flash[:notice]
    assert retur.reload.canceled?
  end

  test "permintaan yang sudah ditolak tidak bisa dibatalkan" do
    retur = buat_permintaan_retur(@order)
    retur.reject(admin_note: "Foto tidak jelas")
    diputuskan = retur.reload.resolved_at

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
    assert retur.reload.rejected?
    assert_equal diputuskan, retur.resolved_at
  end

  test "membatalkan dua kali: yang kedua ditolak tanpa error" do
    buat_permintaan_retur(@order)
    patch cancel_order_return_request_path(@order)

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
  end

  test "pesanan tanpa permintaan: alert, bukan error" do
    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
  end

  test "membatalkan permintaan pesanan milik orang lain menghasilkan 404 dan tidak mengubahnya" do
    milik_lain = buat_pesanan_selesai(user: @lain)
    retur = buat_permintaan_retur(milik_lain)

    patch cancel_order_return_request_path(milik_lain)

    assert_response :not_found
    assert retur.reload.requested?
  end

  test "membatalkan tanpa login diarahkan ke halaman login" do
    retur = buat_permintaan_retur(@order)
    sign_out

    patch cancel_order_return_request_path(@order)

    assert_redirected_to new_session_path
    assert retur.reload.requested?
  end

  test "setelah dibatalkan, pelanggan bisa mengajukan lagi" do
    buat_permintaan_retur(@order)
    patch cancel_order_return_request_path(@order)

    assert_difference -> { ReturnRequest.count }, 1 do
      ajukan
    end

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin.", flash[:notice]
  end

  test "membatalkan permintaan tidak membuat refund dan tidak mengubah stok atau pesanan" do
    buat_permintaan_retur(@order)

    assert_no_difference -> { Refund.count } do
      patch cancel_order_return_request_path(@order)
    end

    assert_equal 3, @produk.reload.stock
    assert @order.reload.completed?
  end

  # ---- resi kirim balik (tahap 4) ----

  def kirim_resi(order = @order, kurir: "JNE", resi: "JNE123456")
    patch ship_back_order_return_request_path(order), params: { return_courier: kurir, return_tracking_number: resi }
  end

  def siapkan_disetujui(order = @order)
    buat_permintaan_retur(order).tap(&:approve)
  end

  test "pelanggan mengisi resi pengiriman balik" do
    retur = siapkan_disetujui

    kirim_resi

    assert_redirected_to order_path(@order)
    assert_equal "Nomor resi tersimpan. Menunggu toko memeriksa barang.", flash[:notice]
    retur.reload
    assert retur.shipped_back?
    assert_equal "JNE", retur.return_courier
    assert_equal "JNE123456", retur.return_tracking_number
    assert_not_nil retur.shipped_back_at
  end

  test "resi kosong ditolak dengan pesan" do
    retur = siapkan_disetujui

    kirim_resi(resi: "   ")

    assert_redirected_to order_path(@order)
    assert_match(/wajib diisi/, flash[:alert])
    assert retur.reload.approved?
  end

  test "kurir di luar daftar ditolak" do
    retur = siapkan_disetujui

    kirim_resi(kurir: "Kurir Gelap")

    assert_redirected_to order_path(@order)
    assert_match(/tidak valid/, flash[:alert])
    assert retur.reload.approved?
  end

  test "resi sesudah batas waktu ditolak" do
    retur = siapkan_disetujui

    travel_to(retur.reload.ship_back_deadline + 1.minute) { kirim_resi }

    assert_redirected_to order_path(@order)
    assert_equal "Batas pengiriman barang sudah lewat.", flash[:alert]
    assert retur.reload.approved?
  end

  test "mengirim resi dua kali: yang kedua ditolak tanpa error dan resi tidak berubah" do
    retur = siapkan_disetujui
    kirim_resi(resi: "PERTAMA")

    kirim_resi(resi: "KEDUA")

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal "PERTAMA", retur.reload.return_tracking_number
  end

  test "permintaan yang belum disetujui belum bisa diisi resinya" do
    retur = buat_permintaan_retur(@order)

    kirim_resi

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert retur.reload.requested?
    assert_nil retur.return_tracking_number
  end

  test "mengirim resi untuk pesanan tanpa permintaan: alert, bukan error" do
    kirim_resi

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa diproses.", flash[:alert]
  end

  test "resi untuk pesanan milik orang lain menghasilkan 404 dan tidak mengubahnya" do
    milik_lain = buat_pesanan_selesai(user: @lain)
    retur = siapkan_disetujui(milik_lain)

    kirim_resi(milik_lain)

    assert_response :not_found
    assert retur.reload.approved?
    assert_nil retur.return_tracking_number
  end

  test "mengirim resi tanpa login diarahkan ke halaman login" do
    retur = siapkan_disetujui
    sign_out

    kirim_resi

    assert_redirected_to new_session_path
    assert retur.reload.approved?
  end

  test "parameter lain tidak bisa mengubah status atau catatan lewat pengiriman resi" do
    retur = siapkan_disetujui

    patch ship_back_order_return_request_path(@order),
          params: { return_courier: "JNE", return_tracking_number: "RESI1", status: "accepted", admin_note: "disetujui", received_at: Time.current.iso8601 }

    retur.reload
    assert retur.shipped_back?
    assert_nil retur.received_at
    assert_not_equal "disetujui", retur.admin_note
  end
end
