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
end
