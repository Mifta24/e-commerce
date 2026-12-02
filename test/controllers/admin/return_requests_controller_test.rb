require "test_helper"

class Admin::ReturnRequestsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan_selesai
    @retur   = buat_permintaan_retur(@order)
    sign_in_as @admin
  end

  test "admin menyetujui permintaan" do
    patch approve_admin_return_request_path(@retur),
          params: { admin_note: "Silakan kirim barangnya", internal_note: "Pelanggan langganan" }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan pengembalian disetujui. Pelanggan diminta mengirim barang kembali.", flash[:notice]

    @retur.reload
    assert @retur.approved?
    assert_not_nil @retur.ship_back_deadline
    assert_equal "Silakan kirim barangnya", @retur.admin_note
    assert_equal "Pelanggan langganan", @retur.internal_note
  end

  test "admin menyetujui tanpa catatan" do
    patch approve_admin_return_request_path(@retur)

    assert_redirected_to admin_order_path(@order)
    assert @retur.reload.approved?
  end

  test "admin menolak dengan catatan" do
    patch reject_admin_return_request_path(@retur),
          params: { admin_note: "Foto tidak menunjukkan kerusakan", internal_note: "Curiga" }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan pengembalian ditolak.", flash[:notice]

    @retur.reload
    assert @retur.rejected?
    assert_equal "Foto tidak menunjukkan kerusakan", @retur.admin_note
    assert_equal "Curiga", @retur.internal_note
  end

  test "menolak tanpa catatan ditolak dengan pesan dan tidak mengubah apa pun" do
    [ nil, "", "   " ].each do |catatan|
      patch reject_admin_return_request_path(@retur), params: { admin_note: catatan }

      assert_redirected_to admin_order_path(@order)
      assert_match(/wajib diisi saat menolak/, flash[:alert])
      assert @retur.reload.requested?, "catatan #{catatan.inspect} tidak boleh menolak permintaan"
    end
  end

  test "menyetujui dua kali: yang kedua ditolak dan batas kirim balik tidak berubah" do
    patch approve_admin_return_request_path(@retur)
    deadline = @retur.reload.ship_back_deadline

    travel_to(1.day.from_now) { patch approve_admin_return_request_path(@retur) }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal deadline, @retur.reload.ship_back_deadline
  end

  test "menyetujui permintaan yang sudah dibatalkan pelanggan ditolak" do
    @retur.cancel

    patch approve_admin_return_request_path(@retur)

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert @retur.reload.canceled?
  end

  test "menolak permintaan yang sudah disetujui ditolak" do
    @retur.approve

    patch reject_admin_return_request_path(@retur), params: { admin_note: "Berubah pikiran" }

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert @retur.reload.approved?
  end

  test "parameter status tidak berpengaruh" do
    patch approve_admin_return_request_path(@retur), params: { status: "accepted", resolved_at: Time.current.iso8601 }

    assert @retur.reload.approved?
    assert_nil @retur.resolved_at
  end

  test "keputusan admin tidak membuat refund dan tidak mengubah stok atau status pesanan" do
    assert_no_difference -> { Refund.count } do
      patch approve_admin_return_request_path(@retur)
    end

    assert_equal 3, @produk.reload.stock
    assert @order.reload.completed?
  end

  test "pelanggan biasa tidak bisa menyetujui atau menolak" do
    sign_out
    sign_in_as @user

    patch approve_admin_return_request_path(@retur)
    assert_redirected_to root_path

    patch reject_admin_return_request_path(@retur), params: { admin_note: "Coba-coba" }
    assert_redirected_to root_path

    assert @retur.reload.requested?
    assert_nil @retur.approved_at
    assert_nil @retur.admin_note
  end

  test "tanpa login diarahkan ke halaman login" do
    sign_out

    patch approve_admin_return_request_path(@retur)

    assert_redirected_to new_session_path
    assert @retur.reload.requested?
  end

  test "permintaan yang tidak ada menghasilkan 404" do
    patch approve_admin_return_request_path(id: 0)
    assert_response :not_found

    patch reject_admin_return_request_path(id: 0), params: { admin_note: "x" }
    assert_response :not_found
  end

  # ---- pemeriksaan barang (tahap 5) ----

  def dikirim_balik
    @retur.approve
    @retur.ship_back(courier: "JNE", tracking_number: "JNE123456")
    @retur.reload
  end

  test "admin menandai barang layak: stok bertambah dan refund dibuat" do
    dikirim_balik

    assert_difference -> { Refund.count }, 1 do
      patch accept_admin_return_request_path(@retur), params: { admin_note: "Barang layak", internal_note: "Kondisi mulus" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Barang diterima dan layak. Refund dibuat dan stok dikembalikan.", flash[:notice]
    @retur.reload
    assert @retur.accepted?
    assert_equal "Barang layak", @retur.admin_note
    assert_equal "Kondisi mulus", @retur.internal_note
    assert_equal 4, @produk.reload.stock
    assert_not_nil @retur.refund
    assert @order.reload.completed?
  end

  test "layak untuk pembayaran gateway menjadwalkan SubmitRefundJob" do
    dikirim_balik

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      patch accept_admin_return_request_path(@retur), params: { admin_note: "Barang layak" }
    end

    assert_enqueued_with(job: SubmitRefundJob, args: [ @retur.reload.refund.id ])
  end

  test "layak untuk pembayaran manual tidak menjadwalkan SubmitRefundJob" do
    @order.payments.confirmed.first.update_columns(channel: Payment.channels[:manual])
    dikirim_balik

    assert_no_enqueued_jobs only: SubmitRefundJob do
      patch accept_admin_return_request_path(@retur), params: { admin_note: "Barang layak" }
    end

    assert @retur.reload.accepted?
  end

  test "admin menandai barang tidak layak tanpa stok dan tanpa refund" do
    dikirim_balik

    assert_no_difference -> { Refund.count } do
      patch reject_item_admin_return_request_path(@retur), params: { admin_note: "Layar retak karena jatuh" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Barang diperiksa dan ditandai tidak layak.", flash[:notice]
    assert @retur.reload.item_rejected?
    assert_equal 3, @produk.reload.stock
  end

  test "admin menandai barang tidak sampai tanpa stok dan tanpa refund" do
    dikirim_balik

    assert_no_difference -> { Refund.count } do
      patch not_received_admin_return_request_path(@retur), params: { admin_note: "Paket tidak pernah tiba" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan ditutup: barang tidak sampai.", flash[:notice]
    assert @retur.reload.not_received?
    assert_nil @retur.received_at
    assert_equal 3, @produk.reload.stock
  end

  test "keputusan tanpa catatan ditolak dan tidak mengubah apa pun" do
    dikirim_balik

    [ :accept_admin_return_request_path, :reject_item_admin_return_request_path, :not_received_admin_return_request_path ].each do |rute|
      [ nil, "", "   " ].each do |catatan|
        assert_no_difference -> { Refund.count } do
          patch public_send(rute, @retur), params: { admin_note: catatan }
        end

        assert_redirected_to admin_order_path(@order)
        assert_match(/wajib diisi untuk keputusan pemeriksaan/, flash[:alert], "#{rute} catatan #{catatan.inspect}")
        assert @retur.reload.shipped_back?
        assert_equal 3, @produk.reload.stock
      end
    end
  end

  test "layak dua kali: yang kedua ditolak dan stok bertambah sekali" do
    dikirim_balik
    patch accept_admin_return_request_path(@retur), params: { admin_note: "Barang layak" }

    assert_no_difference -> { Refund.count } do
      patch accept_admin_return_request_path(@retur), params: { admin_note: "Barang layak lagi" }
    end

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal 4, @produk.reload.stock
  end

  test "keputusan pada permintaan yang belum dikirim balik ditolak" do
    [ :requested, :approved ].each do |status|
      hapus_retur
      retur = buat_permintaan_retur(@order)
      retur.approve if status == :approved

      patch accept_admin_return_request_path(retur), params: { admin_note: "Catatan" }
      assert_equal "Permintaan ini sudah diproses.", flash[:alert], "accept dari #{status}"

      patch reject_item_admin_return_request_path(retur), params: { admin_note: "Catatan" }
      patch not_received_admin_return_request_path(retur), params: { admin_note: "Catatan" }

      assert_equal status.to_s, retur.reload.status
      assert_equal 3, @produk.reload.stock
    end
    assert_equal 0, Refund.count
  end

  test "pelanggan biasa tidak bisa memutuskan pemeriksaan" do
    dikirim_balik
    sign_out
    sign_in_as @user

    assert_no_difference -> { Refund.count } do
      patch accept_admin_return_request_path(@retur), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
      patch reject_item_admin_return_request_path(@retur), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
      patch not_received_admin_return_request_path(@retur), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
    end

    assert @retur.reload.shipped_back?
    assert_equal 3, @produk.reload.stock
  end

  test "pemeriksaan tanpa login diarahkan ke halaman login" do
    dikirim_balik
    sign_out

    patch accept_admin_return_request_path(@retur), params: { admin_note: "Coba-coba" }

    assert_redirected_to new_session_path
    assert @retur.reload.shipped_back?
  end

  test "pemeriksaan permintaan yang tidak ada menghasilkan 404" do
    [ :accept_admin_return_request_path, :reject_item_admin_return_request_path, :not_received_admin_return_request_path ].each do |rute|
      patch public_send(rute, id: 0), params: { admin_note: "x" }
      assert_response :not_found, rute.to_s
    end
  end

  test "parameter status dan refund_id tidak berpengaruh pada pemeriksaan" do
    dikirim_balik

    patch reject_item_admin_return_request_path(@retur),
          params: { admin_note: "Tidak layak", status: "accepted", refund_id: 999 }

    @retur.reload
    assert @retur.item_rejected?
    assert_nil @retur.refund_id
  end

  def hapus_retur
    ReturnRequest.where(order: @order).delete_all
  end

  # ---- daftar permintaan retur (tahap 6, Task 2) ----

  # satu permintaan per status; @retur (requested) sudah ada dari setup
  def siapkan_satu_per_status
    daftar = { "requested" => [ @order, @retur ] }
    (ReturnRequest.statuses.keys - [ "requested" ]).each do |status|
      pesanan = buat_pesanan_selesai
      daftar[status] = [ pesanan, buat_permintaan_retur(pesanan, status: status.to_sym) ]
    end
    daftar
  end

  def tautan_pesanan(pesanan) = admin_order_path(pesanan)

  def ada_tautan_pesanan?(pesanan)
    css_select("a[href='#{tautan_pesanan(pesanan)}']").any?
  end

  def baris_status
    css_select("tbody .badge").map { |badge| badge.text.strip }
  end

  test "admin melihat daftar semua permintaan retur" do
    daftar = siapkan_satu_per_status

    get admin_return_requests_path

    assert_response :success
    assert_select "h1", text: /Permintaan Retur/
    daftar.each do |status, (pesanan, _)|
      assert ada_tautan_pesanan?(pesanan), "permintaan #{status} harus ada di daftar"
    end
    assert_select "body", text: /Budi/
    assert_select "body", text: /Barang rusak/

    # setiap baris punya tautan "Lihat" ke halaman pesanannya
    tujuan_lihat = css_select("a").select { |a| a.text.strip == "Lihat" }.map { |a| a["href"] }.sort
    assert_equal daftar.values.map { |(pesanan, _)| tautan_pesanan(pesanan) }.sort, tujuan_lihat
  end

  test "filter status hanya menampilkan permintaan berstatus itu" do
    daftar = siapkan_satu_per_status

    daftar.each_key do |status|
      get admin_return_requests_path(status: status)

      assert_response :success
      daftar.each do |lain, (pesanan, _)|
        if lain == status
          assert ada_tautan_pesanan?(pesanan), "filter #{status} harus memuat permintaan #{lain}"
        else
          assert_not ada_tautan_pesanan?(pesanan), "filter #{status} tidak boleh memuat permintaan #{lain}"
        end
      end
    end
  end

  test "baris pada filter memakai badge status yang sesuai" do
    siapkan_satu_per_status
    pesanan = buat_pesanan_selesai
    buat_permintaan_retur(pesanan, status: :approved) # dua permintaan approved

    get admin_return_requests_path(status: "approved")

    assert_equal [ "Disetujui", "Disetujui" ], baris_status
  end

  test "ada tautan filter untuk semua status" do
    get admin_return_requests_path

    ReturnRequest.statuses.each_key do |status|
      assert css_select("a[href*='status=#{status}']").any?, "tautan filter #{status} harus ada"
    end
  end

  test "filter yang tidak dikenal diabaikan dan menampilkan semua tanpa error" do
    daftar = siapkan_satu_per_status

    [ { status: "ngawur" }, { status: [ "x" ] }, { status: { foo: "bar" } }, { status: "" } ].each do |param|
      get admin_return_requests_path(param)

      assert_response :success, "param #{param.inspect}"
      daftar.each_value { |(pesanan, _)| assert ada_tautan_pesanan?(pesanan) }
    end
  end

  test "halaman yang tidak masuk akal tidak membuat error" do
    [ "abc", "-5", "0", "99999" ].each do |halaman|
      get admin_return_requests_path(page: halaman)

      assert_response :success, "page=#{halaman}"
    end
  end

  test "urutan terbaru dulu" do
    lama = buat_pesanan_selesai
    buat_permintaan_retur(lama).update_columns(created_at: 3.days.ago)
    baru = buat_pesanan_selesai
    buat_permintaan_retur(baru)

    get admin_return_requests_path

    assert response.body.index(tautan_pesanan(baru)) < response.body.index(tautan_pesanan(lama)),
           "permintaan terbaru harus tampil sebelum yang lama"
  end

  test "paginasi 20 per halaman" do
    20.times { buat_permintaan_retur(buat_pesanan_selesai) } # ditambah @retur: total 21

    get admin_return_requests_path
    halaman_1 = css_select("a[href^='/admin/orders/']").map { |a| a["href"] }.uniq.size

    get admin_return_requests_path(page: 2)
    halaman_2 = css_select("a[href^='/admin/orders/']").map { |a| a["href"] }.uniq.size

    assert_equal 20, halaman_1
    assert_equal 1, halaman_2
  end

  test "daftar kosong menampilkan keterangan" do
    hapus_retur

    get admin_return_requests_path

    assert_response :success
    assert_match(/Belum ada permintaan retur\./, response.body)
  end

  test "catatan internal tidak tampil di daftar" do
    @retur.update_columns(internal_note: "RAHASIA-DAFTAR")

    get admin_return_requests_path

    assert_response :success
    assert_no_match(/RAHASIA-DAFTAR/, response.body)
  end

  test "pelanggan biasa dialihkan dari daftar retur" do
    sign_out
    sign_in_as @user

    get admin_return_requests_path

    assert_redirected_to root_path
  end

  test "daftar retur tanpa login diarahkan ke halaman login" do
    sign_out

    get admin_return_requests_path

    assert_redirected_to new_session_path
  end

  # ---- sidebar ----

  def tautan_retur_sidebar
    css_select("nav.admin-nav a").find { |a| a.text.include?("Retur") }
  end

  test "sidebar menampilkan tautan Retur dengan jumlah yang menunggu tindakan" do
    buat_permintaan_retur(buat_pesanan_selesai)                         # requested (2 dengan @retur)
    buat_permintaan_retur(buat_pesanan_selesai, status: :shipped_back)  # menunggu admin
    buat_permintaan_retur(buat_pesanan_selesai, status: :approved)      # menunggu pelanggan: tidak dihitung
    buat_permintaan_retur(buat_pesanan_selesai, status: :accepted)      # selesai: tidak dihitung

    get admin_root_path

    tautan = tautan_retur_sidebar
    assert_not_nil tautan, "tautan Retur harus ada di sidebar"
    assert_equal admin_return_requests_path, tautan["href"]
    assert_equal "3", tautan.at_css(".badge")&.text&.strip
  end

  test "tanpa permintaan yang menunggu, lencana tidak tampil tapi tautan tetap ada" do
    @retur.update_columns(status: ReturnRequest.statuses[:accepted])

    get admin_root_path

    tautan = tautan_retur_sidebar
    assert_not_nil tautan
    assert_nil tautan.at_css(".badge")
  end

  test "tautan Retur aktif di halaman daftar" do
    get admin_return_requests_path

    aktif = css_select("nav.admin-nav a.active").map { |a| a.text.strip }
    assert aktif.any? { |teks| teks.include?("Retur") }, "tautan Retur harus aktif, aktif sekarang: #{aktif.inspect}"
  end
end
