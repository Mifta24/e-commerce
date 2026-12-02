require "test_helper"

# Alur retur dari awal sampai akhir lewat HTTP, dengan dua sesi bergantian (pelanggan dan admin).
class ReturnFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  setup do
    @pelanggan = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin     = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @produk    = Product.create!(name: "Produk A", price: 10_000, stock: 2) # stok sesudah checkout
    @pesanan   = buat_pesanan(user: @pelanggan, produk: @produk, status: :shipped)
    @pesanan.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    @pesanan.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                              external_id: "ch_flow1", paid_at: 2.days.ago)
  end

  def masuk_sebagai(user)
    sign_out
    sign_in_as user
  end

  def foto
    Rack::Test::UploadedFile.new(StringIO.new(PNG), "image/png", original_filename: "bukti.png")
  end

  # pelanggan menerima barang, mengajukan retur; admin menyetujui; pelanggan mengirim balik
  def sampai_dikirim_balik
    masuk_sebagai @pelanggan
    patch receive_order_path(@pesanan)
    assert @pesanan.reload.completed?

    post order_return_request_path(@pesanan),
         params: { return_request: { reason: "Barang rusak", description: "Layar pecah", photos: [ foto ] } }
    retur = ReturnRequest.find_by!(order: @pesanan)
    assert retur.requested?

    masuk_sebagai @admin
    patch approve_admin_return_request_path(retur), params: { admin_note: "Silakan kirim ke gudang" }
    assert retur.reload.approved?

    masuk_sebagai @pelanggan
    patch ship_back_order_return_request_path(@pesanan), params: { return_courier: "JNE", return_tracking_number: "BALIK123" }
    assert retur.reload.shipped_back?
    get order_path(@pesanan)
    assert_match(/Barang sedang dikirim balik/, response.body)

    retur
  end

  test "alur penuh: barang layak mengembalikan stok, membuat refund, dan mengeluarkan pesanan dari penjualan" do
    retur = sampai_dikirim_balik
    assert_includes Order.laku, @pesanan, "sebelum diperiksa, pesanan masih penjualan"

    masuk_sebagai @admin
    get admin_order_path(@pesanan)
    assert_select "body", text: /BALIK123/

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      patch accept_admin_return_request_path(retur), params: { admin_note: "Barang layak", internal_note: "RAHASIA-ALUR" }
    end

    assert retur.reload.accepted?
    assert_equal 3, @produk.reload.stock, "stok bertambah sebesar jumlah pesanan"
    refund = Refund.find_by!(order: @pesanan)
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal refund, retur.refund
    assert_enqueued_with(job: SubmitRefundJob, args: [ refund.id ])
    assert @pesanan.reload.completed?, "status pesanan tidak berubah"

    assert_not_includes Order.laku, @pesanan, "pesanan yang direfund bukan penjualan lagi"
    get admin_root_path
    pendapatan, jumlah = css_select(".fs-4.fw-semibold").first(2).map { |el| el.text.strip }
    assert_equal "Rp0", pendapatan
    assert_equal "0", jumlah

    masuk_sebagai @pelanggan
    get order_path(@pesanan)
    assert_match(/Barang diterima\. Dana dikembalikan lewat refund\./, response.body)
    assert_match(/Pengembalian dana/, response.body)
    assert_no_match(/RAHASIA-ALUR/, response.body)
  end

  test "alur penuh: barang tidak sampai menutup permintaan tanpa stok dan tanpa refund" do
    retur = sampai_dikirim_balik

    masuk_sebagai @admin
    assert_no_enqueued_jobs only: SubmitRefundJob do
      patch not_received_admin_return_request_path(retur), params: { admin_note: "Paket tidak pernah tiba" }
    end

    assert retur.reload.not_received?
    assert_equal 2, @produk.reload.stock
    assert_equal 0, Refund.count
    assert_includes Order.laku, @pesanan, "tanpa refund, pesanan tetap penjualan"

    masuk_sebagai @pelanggan
    get order_path(@pesanan)
    assert_match(/Barang tidak sampai ke toko\./, response.body)
    assert_no_match(/diperiksa/i, response.body)
  end

  test "alur penuh: barang tidak layak menutup permintaan tanpa stok dan tanpa refund" do
    retur = sampai_dikirim_balik

    masuk_sebagai @admin
    patch reject_item_admin_return_request_path(retur), params: { admin_note: "Layar retak karena jatuh" }

    assert retur.reload.item_rejected?
    assert_equal 2, @produk.reload.stock
    assert_equal 0, Refund.count
    assert_includes Order.laku, @pesanan

    masuk_sebagai @pelanggan
    get order_path(@pesanan)
    assert_match(/dinyatakan tidak layak/, response.body)
  end

  test "permintaan yang sudah diputuskan tidak bisa diputuskan ulang oleh admin maupun dibatalkan pelanggan" do
    retur = sampai_dikirim_balik
    masuk_sebagai @admin
    patch accept_admin_return_request_path(retur), params: { admin_note: "Barang layak" }

    patch not_received_admin_return_request_path(retur), params: { admin_note: "Berubah pikiran" }
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]

    masuk_sebagai @pelanggan
    patch cancel_order_return_request_path(@pesanan)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]

    assert retur.reload.accepted?
    assert_equal 3, @produk.reload.stock
    assert_equal 1, Refund.count
  end
end
