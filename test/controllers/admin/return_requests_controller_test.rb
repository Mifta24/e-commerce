require "test_helper"

class Admin::ReturnRequestsControllerTest < ActionDispatch::IntegrationTest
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
end
