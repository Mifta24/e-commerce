require "test_helper"

class Admin::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @admin
  end

  test "admin sees a gateway payment without errors" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_abc123")

    get admin_order_path(@order)

    assert_response :success
    assert_select "p", text: /Bayar online/
    assert_select "p", text: /ch_abc123/
  end

  test "admin sees only that order's callback history" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_abc123")
    WebhookEvent.create!(provider: "fake", event_id: "evt_1", event_type: "payment.paid",
                         payment_external_id: "ch_abc123", payload: "{}", outcome: :applied, processed_at: Time.current)
    WebhookEvent.create!(provider: "fake", event_id: "evt_2", event_type: "payment.expired",
                         payment_external_id: "ch_other_order", payload: "{}", outcome: :ignored, processed_at: Time.current)

    get admin_order_path(@order)

    assert_response :success
    assert_select "h2", text: /Riwayat callback/
    assert_select "td", text: /payment\.paid/
    assert_select "td", text: /applied/
    assert_select "td", text: /payment\.expired/, count: 0
  end

  test "order without callbacks shows an empty-state message, not an error" do
    get admin_order_path(@order)

    assert_response :success
    assert_select "body", text: /Belum ada callback/
  end

  # ---- refund (stage 5) ----

  def prepare_refund(channel:, status: :requested)
    @order.update!(status: :canceled)
    payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                      external_id: "ch_abc123", paid_at: Time.current)
    payment.update_columns(channel: Payment.channels[channel])
    Refund.request!(payment: payment, reason: "Pesanan dibatalkan").tap { |r| r.update!(status: status) }
  end

  test "admin sees the order's refund and the mark-complete button for a pending manual refund with an account" do
    refund = prepare_refund(channel: :manual)
    refund.submit_account(bank: "BCA", number: "0123456789", holder: "Budi")

    get admin_order_path(@order)

    assert_select "h2", text: /Pengembalian dana/
    assert_select "body", text: /Rp10\.000/
    assert_select "form[action=?]", complete_admin_refund_path(refund)
  end

  test "admin sees the retry button for a failed refund" do
    refund = prepare_refund(channel: :gateway, status: :failed)

    get admin_order_path(@order)

    assert_select "form[action=?]", retry_admin_refund_path(refund)
  end

  test "order without a refund does not show the refund section" do
    get admin_order_path(@order)

    assert_select "h2", text: /Pengembalian dana/, count: 0
  end

  # ---- return (stage 3) ----

  def prepare_return(status: :requested)
    order = create_completed_order(user: @user, product: @product)
    return_request   = create_return_request(order, status: status)
    return_request.update_columns(description: "Layar pecah di sudut", internal_note: "Catatan rahasia admin")
    return_request.photos.attach(io: StringIO.new("y"), filename: "b.png", content_type: "image/png", identify: false)
    [ order, return_request ]
  end

  def action_present?(path)
    css_select("form[action='#{path}'], [formaction='#{path}']").any?
  end

  test "admin sees the Retur section with reason, description, photos, and internal note" do
    order, return_request = prepare_return

    get admin_order_path(order)

    assert_response :success
    assert_select "h2", text: /Retur/
    assert_select "body", text: /Barang rusak/
    assert_select "body", text: /Layar pecah di sudut/
    assert_select "body", text: /Catatan rahasia admin/
    assert_select "body", text: /Menunggu persetujuan/
    assert_select "a[href*='active_storage']", count: 2
    assert_equal 2, return_request.reload.photos.count, "the test prepares two photos"
  end

  test "Setujui and Tolak buttons appear for a requested request" do
    order, return_request = prepare_return

    get admin_order_path(order)

    assert action_present?(approve_admin_return_request_path(return_request))
    assert action_present?(reject_admin_return_request_path(return_request))
    assert_select "textarea[name=admin_note], input[name=admin_note]"
    assert_select "textarea[name=internal_note], input[name=internal_note]"
  end

  test "Setujui and Tolak buttons do not appear for statuses other than requested" do
    (ReturnRequest.statuses.keys - [ "requested" ]).each do |status|
      order, return_request = prepare_return(status: status.to_sym)

      get admin_order_path(order)

      assert_response :success
      assert_not action_present?(approve_admin_return_request_path(return_request)), "approve must not be shown for #{status}"
      assert_not action_present?(reject_admin_return_request_path(return_request)), "reject must not be shown for #{status}"
    end
  end

  test "approved request shows the ship-back deadline" do
    order, return_request = prepare_return
    return_request.approve(admin_note: "Silakan kirim")

    get admin_order_path(order)

    assert_select "body", text: /Disetujui/
    assert_select "body", text: /#{return_request.reload.ship_back_deadline.strftime("%d-%m-%Y %H:%M")}/
    assert_select "body", text: /Silakan kirim/
  end

  test "order without a request does not show the Retur section" do
    get admin_order_path(@order)

    assert_select "h2", text: /Retur/, count: 0
  end

  test "canceled request is still shown in admin history with the Dibatalkan badge" do
    order, = prepare_return(status: :canceled)

    get admin_order_path(order)

    assert_select "h2", text: /Retur/
    assert_select "body", text: /Dibatalkan/
  end

  # ---- item inspection on the admin page (stage 5) ----

  def prepare_shipped_back_return
    order = create_completed_order(user: @user, product: @product)
    [ order, create_shipped_back_return(order) ]
  end

  def inspection_paths(return_request)
    [ accept_admin_return_request_path(return_request), reject_item_admin_return_request_path(return_request), not_received_admin_return_request_path(return_request) ]
  end

  test "shipped_back request shows courier, tracking number, and the three inspection buttons" do
    order, return_request = prepare_shipped_back_return

    get admin_order_path(order)

    assert_response :success
    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP12345/
    inspection_paths(return_request).each { |path| assert action_present?(path), "action #{path} must be present" }
    assert_select "textarea[name=admin_note], input[name=admin_note]"
    assert_select "textarea[name=internal_note], input[name=internal_note]"
  end

  test "inspection buttons do not appear for statuses other than shipped_back" do
    (ReturnRequest.statuses.keys - [ "shipped_back" ]).each do |status|
      order, return_request = prepare_return(status: status.to_sym)

      get admin_order_path(order)

      assert_response :success
      inspection_paths(return_request).each { |path| assert_not action_present?(path), "#{path} must not be shown for #{status}" }
    end
  end

  test "courier, tracking number, and notes are still shown after the request is decided" do
    order, return_request = prepare_shipped_back_return
    return_request.accept(admin_note: "Barang layak", internal_note: "Kondisi mulus")

    get admin_order_path(order)

    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP12345/
    assert_select "body", text: /Barang layak/
    assert_select "body", text: /Kondisi mulus/
    assert_select "body", text: /Diterima, dana dikembalikan/
    inspection_paths(return_request).each { |path| assert_not action_present?(path) }
  end
end
