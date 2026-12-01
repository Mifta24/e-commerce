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

    assert_select "body", text: /Pengembalian dana/, count: 0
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
    assert_select "body", text: /Diterima/, count: 0
  end
end
