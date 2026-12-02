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
end
