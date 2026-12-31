require "test_helper"

class OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user       = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product    = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order      = create_order(user: @user, product: @product, status: :pending)
    @charge     = FakeGateway::Charge.create!(amount: 10_000)
    @payment    = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
    sign_in_as @user
  end

  test "too many checkout attempts are redirected back to the cart with a warning and create no order" do
    cart = @user.create_cart!
    cart.add_product(@product, 1)
    # the test cache stores nothing; simulate a count that is already over the limit
    OrdersController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    assert_no_difference -> { Order.count } do
      post orders_path, params: { address_id: 1 }
    end

    assert_redirected_to cart_path
    assert_match(/Terlalu banyak pesanan/, flash[:alert])
    assert_equal 3, @product.reload.stock # the stock was not touched
  ensure
    OrdersController.cache_store.singleton_class.remove_method(:increment)
  end

  test "checkout requires a shipping address owned by the buyer" do
    cart = @user.create_cart!
    cart.add_product(@product, 1)
    other_address = @other_user.addresses.create!(
      recipient_name: "Sari", phone: "08123456789", street: "Jl. Melati",
      city: "Bandung", province: "Jawa Barat", postal_code: "40111"
    )

    assert_no_difference ["Order.count", "OrderItem.count"] do
      post orders_path, params: { address_id: other_address.id }
    end

    assert_redirected_to new_order_path
    assert_equal "Pilih alamat pengiriman dulu.", flash[:alert]
    assert_equal 3, @product.reload.stock
    assert_equal 1, cart.cart_items.sole.quantity
  end

  test "customer can cancel an order whose online payment is still waiting" do
    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan dibatalkan.", flash[:notice]
    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
    assert_equal 4, @product.reload.stock
  end

  test "canceling twice restores stock only once" do
    patch cancel_order_path(@order)

    assert_no_difference -> { @product.reload.stock } do
      patch cancel_order_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert @order.reload.canceled?
    assert_equal 4, @product.reload.stock
  end

  test "order page with a waiting payment offers the cancel order button" do
    get order_path(@order)

    assert_select "button, input[type=submit]", text: /Batalkan pesanan/
  end

  test "the payment check requests a Turbo refresh after the webhook confirms payment" do
    status_path = order_path(@order, format: :turbo_stream, payment_id: @payment.id)
    get status_path
    assert_response :no_content

    callback = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.paid")
    post webhooks_payments_path, params: callback.body, headers: callback.headers
    assert_response :ok

    get status_path
    assert_response :success
    assert_select 'turbo-stream[action="refresh"]'

    get order_path(@order)
    assert_select "#order-payment", text: /Pembayaran sudah dikonfirmasi/
    assert_select '[data-controller="payment-status"]', count: 0
    assert_select "button, input[type=submit]", text: /Batalkan pesanan/, count: 0
  end

  test "an expired gateway charge is displayed as expired and can be replaced" do
    callback = FakeGateway::WebhookRequest.build(charge: @charge, type: "payment.expired")
    post webhooks_payments_path, params: callback.body, headers: callback.headers
    assert_response :ok

    get order_path(@order, format: :turbo_stream, payment_id: @payment.id)
    assert_select 'turbo-stream[action="refresh"]'

    get order_path(@order)
    assert_select "#order-payment", text: /Tagihan online kedaluwarsa/
    assert_select "form[action=?]", order_online_payment_path(@order)
  end

  test "the payment check is available only to the order owner" do
    sign_out
    sign_in_as @other_user

    get order_path(@order, format: :turbo_stream, payment_id: @payment.id)
    assert_response :not_found
  end

  test "normal Turbo navigation still renders the order detail page" do
    get order_path(@order), headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }

    assert_response :success
    assert_select "#order-payment", text: /Menunggu pembayaran online/
  end

  test "customer cannot cancel an order whose transfer proof is being reviewed by an admin" do
    @payment.update_columns(channel: Payment.channels[:manual], status: Payment.statuses[:submitted])

    patch cancel_order_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.pending?
  end

  test "customer cannot cancel an order that is already paid" do
    @payment.settle!

    patch cancel_order_path(@order)

    assert_equal "Pesanan ini tidak bisa dibatalkan.", flash[:alert]
    assert @order.reload.paid?
  end

  test "another user's order is not found" do
    sign_out
    sign_in_as @other_user

    patch cancel_order_path(@order)

    assert_response :not_found
    assert @order.reload.pending?
  end

  # ---- customer sees the refund status (stage 5) ----

  def refund_with_status(status)
    @order.update!(status: :canceled)
    @payment.update_columns(status: Payment.statuses[:canceled]) # release the 'one active payment' index
    payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                      external_id: "ch_refund", paid_at: Time.current)
    Refund.request!(payment: payment, reason: "Pesanan dibatalkan").tap { |r| r.update!(status: status) }
  end

  test "customer sees a refund that is being processed" do
    refund_with_status(:requested)

    get order_path(@order)

    assert_select "body", text: /Pengembalian dana/
    assert_select "body", text: /sedang diproses/
  end

  test "customer sees a refund that succeeded" do
    refund_with_status(:succeeded)

    get order_path(@order)

    assert_select "body", text: /sudah dikembalikan/
  end

  test "customer sees a failed refund without technical details" do
    refund_with_status(:failed)

    get order_path(@order)

    assert_select "body", text: /admin akan menanganinya/
  end

  test "order without a refund shows no refund information" do
    get order_path(@order)

    assert_no_match(/Pengembalian dana/, response.body)
  end

  # ---- "Pesanan Selesai" button (the customer finishes the order) ----

  CONFIRM_TEXT = "Setelah pesanan selesai, pengembalian tidak bisa diajukan lagi. Lanjutkan?".freeze
  IN_PROGRESS  = %i[requested approved shipped_back].freeze
  ENDED_WITHOUT_REFUND = %i[rejected item_rejected not_received expired canceled].freeze

  def create_shipped_order(user: @user)
    create_order(user: user, product: @product, status: :shipped).tap do |order|
      order.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    end
  end

  # a return in a running status, reached through the real transitions (approve sets the ship-back deadline, ship_back the tracking number)
  def create_running_return(order, status)
    case status
    when :requested    then create_return_request(order)
    when :approved     then create_return_request(order).tap(&:approve)
    when :shipped_back then create_shipped_back_return(order)
    end
  end

  def finish_button_present?
    css_select("button, input[type=submit]").any? { |el| el.text.to_s.include?("Pesanan Selesai") || el["value"].to_s.include?("Pesanan Selesai") }
  end

  test "customer completes an order that has been shipped" do
    shipped_order = create_shipped_order

    patch receive_order_path(shipped_order)

    assert_redirected_to order_path(shipped_order)
    assert_equal "Pesanan selesai. Terima kasih!", flash[:notice]
    assert shipped_order.reload.completed?
    assert_not_nil shipped_order.completed_at
  end

  test "customer completes a delivered order" do
    delivered_order = create_delivered_order

    patch receive_order_path(delivered_order)

    assert_redirected_to order_path(delivered_order)
    assert_equal "Pesanan selesai. Terima kasih!", flash[:notice]
    assert delivered_order.reload.completed?
    assert_not_nil delivered_order.completed_at
  end

  test "customer completes a delivered order whose return ended without a refund" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order, status: :rejected)

    patch receive_order_path(delivered_order)

    assert_equal "Pesanan selesai. Terima kasih!", flash[:notice]
    assert delivered_order.reload.completed?
  end

  test "pressing twice does not error and does not change the completion time" do
    shipped_order = create_shipped_order

    patch receive_order_path(shipped_order)
    first_completed_at = shipped_order.reload.completed_at

    patch receive_order_path(shipped_order)

    assert_redirected_to order_path(shipped_order)
    assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert]
    assert_equal first_completed_at, shipped_order.reload.completed_at
  end

  test "receive is refused for a completed order and for an order with a return in progress" do
    completed_order = create_completed_order(completed_at: Time.zone.local(2026, 11, 20, 10, 0))

    patch receive_order_path(completed_order)

    assert_redirected_to order_path(completed_order)
    assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert]
    assert_equal Time.zone.local(2026, 11, 20, 10, 0), completed_order.reload.completed_at

    IN_PROGRESS.each do |status|
      order = create_delivered_order
      create_running_return(order, status)

      patch receive_order_path(order)

      assert_redirected_to order_path(order)
      assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert], "return #{status}"
      assert order.reload.delivered?, "return #{status}: the order must stay delivered"
      assert_nil order.completed_at, "return #{status}"
    end
  end

  test "another user's order cannot be completed" do
    shipped_order = create_shipped_order
    sign_out
    sign_in_as @other_user

    patch receive_order_path(shipped_order)

    assert_response :not_found
    assert shipped_order.reload.shipped?
    assert_nil shipped_order.completed_at
  end

  test "an order that has not been shipped cannot be completed" do
    paid_order = create_order(user: @user, product: @product, status: :paid)

    patch receive_order_path(paid_order)

    assert_redirected_to order_path(paid_order)
    assert_equal "Pesanan ini tidak bisa diselesaikan.", flash[:alert]
    assert paid_order.reload.paid?
    assert_nil paid_order.completed_at
  end

  test "without login, redirects to the login page" do
    shipped_order = create_shipped_order
    sign_out

    patch receive_order_path(shipped_order)

    assert_redirected_to new_session_path
    assert shipped_order.reload.shipped?
  end

  test "Pesanan Selesai button appears for shipped and delivered orders with the confirm text" do
    [ create_shipped_order, create_delivered_order ].each do |order|
      get order_path(order)

      assert_select "form[action=?][data-turbo-confirm=?]", receive_order_path(order), CONFIRM_TEXT
      assert finish_button_present?, "#{order.status}: the Pesanan Selesai button must be present"
    end
  end

  test "the old Pesanan Diterima button is gone" do
    [ create_shipped_order, create_delivered_order ].each do |order|
      get order_path(order)

      assert_select "button, input[type=submit]", text: /Pesanan Diterima/, count: 0
    end
  end

  test "Pesanan Selesai is hidden while a return is in progress" do
    IN_PROGRESS.each do |status|
      order = create_delivered_order
      create_running_return(order, status)

      get order_path(order)

      assert_select "form[action=?]", receive_order_path(order), count: 0
      assert_not finish_button_present?, "return #{status}: the Pesanan Selesai button must be hidden"
    end
  end

  test "Pesanan Selesai is back after a return ended without a refund" do
    ENDED_WITHOUT_REFUND.each do |status|
      order = create_delivered_order
      create_return_request(order, status: status)

      get order_path(order)

      assert_select "form[action=?]", receive_order_path(order)
    end
  end

  test "pending, paid and completed order pages do not show the Pesanan Selesai button" do
    pending_order   = create_order(user: @user, product: @product, status: :pending)
    paid_order      = create_order(user: @user, product: @product, status: :paid)
    completed_order = create_order(user: @user, product: @product, status: :completed)

    [ pending_order, paid_order, completed_order ].each do |order|
      get order_path(order)

      assert_select "form[action=?]", receive_order_path(order), count: 0
      assert_not finish_button_present?, "#{order.status}: no Pesanan Selesai button"
    end
  end

  test "delivered status shows the Sudah Sampai badge" do
    get order_path(create_delivered_order)

    assert_select ".badge", text: "Sudah Sampai"
  end

  test "page shows the delivery date for a delivered order and none for a shipped one" do
    delivered_order = create_delivered_order(delivered_at: Time.zone.local(2026, 12, 1, 10, 0))

    get order_path(delivered_order)
    assert_select "body", text: /Sampai:? 01-12-2026/

    get order_path(create_shipped_order)
    assert_no_match(/Sampai:? \d{2}-\d{2}-\d{4}/, response.body)
  end

  test "page shows the auto-complete date" do
    delivered_order = create_delivered_order(delivered_at: Time.zone.local(2026, 12, 1, 10, 0))   # + 3 days
    shipped_order   = create_shipped_order.tap { |o| o.update!(shipped_at: Time.zone.local(2026, 12, 1, 10, 0)) }   # + 5 days

    get order_path(delivered_order)
    assert_select "body", text: /Selesai otomatis pada 04-12-2026/

    get order_path(shipped_order)
    assert_select "body", text: /Selesai otomatis pada 06-12-2026/
  end

  test "completed and paid order pages show no auto-complete date" do
    [ create_completed_order, create_order(user: @user, product: @product, status: :paid) ].each do |order|
      get order_path(order)

      assert_no_match(/Selesai otomatis/, response.body)
    end
  end

  test "page says auto-completion is paused while a return is in progress" do
    IN_PROGRESS.each do |status|
      order = create_delivered_order
      create_running_return(order, status)

      get order_path(order)

      assert_select "body", text: /Penyelesaian otomatis ditunda/, message: "return #{status}"
      assert_no_match(/Selesai otomatis pada/, response.body, "return #{status}")
    end
  end

  test "a completed order with a running legacy return says nothing about auto-completion" do
    order = create_completed_order
    order.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 6.days.ago)   # so the Pengiriman panel is shown
    create_running_return(order, :requested)

    get order_path(order)

    assert_response :success
    assert_no_match(/Penyelesaian otomatis ditunda/, response.body)
    assert_no_match(/Selesai otomatis/, response.body)
  end

  test "a shipped order shows no empty Sampai label" do
    get order_path(create_shipped_order)

    assert_no_match(/Sampai/, response.body)
  end

  test "page does not say auto-completion is paused when no return is in progress" do
    get order_path(create_delivered_order)

    assert_no_match(/Penyelesaian otomatis ditunda/, response.body)
  end

  test "completed order page shows the completion date as Selesai, not Diterima" do
    completed_order = create_shipped_order
    completed_order.receive
    completed_order.update_columns(completed_at: Time.zone.local(2026, 11, 20, 10, 0))

    get order_path(completed_order)

    assert_select "body", text: /Selesai:? 20-11-2026/
    assert_no_match(/Diterima/, response.body)
  end

  test "legacy completed order without completed_at does not break the page" do
    completed_order = create_order(user: @user, product: @product, status: :completed)

    get order_path(completed_order)

    assert_response :success
    assert_no_match(/Selesai:/, response.body)
    assert_no_match(/Diterima/, response.body)
  end

  # ---- rating form on the order page: only once THIS order is completed, and no return running ----

  test "paid order page hides the rating form even if the same product was received in an earlier order" do
    create_order(user: @user, product: @product, status: :completed)
    paid_order = create_order(user: @user, product: @product, status: :paid)

    get order_path(paid_order)

    assert_response :success
    assert_select "#rating", count: 0
  end

  test "completed order page shows the rating form" do
    completed_order = create_order(user: @user, product: @product, status: :completed)

    get order_path(completed_order)

    assert_select "#rating form"
  end

  test "rating form is hidden for a delivered order" do
    get order_path(create_delivered_order)

    assert_response :success
    assert_select "#rating", count: 0
  end

  test "rating form is shown for a completed order whose return ended without a refund" do
    ENDED_WITHOUT_REFUND.each do |status|
      order = create_completed_order
      create_return_request(order, status: status)

      get order_path(order)

      assert_select "#rating form", message: "return #{status}"
    end
  end

  test "rating form is hidden while a legacy completed order has a return in progress" do
    IN_PROGRESS.each do |status|
      order = create_completed_order
      create_running_return(order, status)

      get order_path(order)

      assert_response :success
      assert_select "#rating", count: 0, message: "return #{status}"
    end
  end

  test "rating form is hidden after a return was accepted" do
    order = create_delivered_order
    create_shipped_back_return(order).accept(admin_note: "Barang dalam kondisi baik")

    get order_path(order)

    assert_response :success
    assert_select "#rating", count: 0
  end

  # ---- return request submission on the order page (return stage 2) ----

  test "eligible order shows the Ajukan Pengembalian link" do
    delivered_order = create_delivered_order

    get order_path(delivered_order)

    assert_select "a[href=?]", new_order_return_request_path(delivered_order), text: /Ajukan Pengembalian/
  end

  test "Ajukan Pengembalian link does not appear when the order is not eligible" do
    shipped_order    = create_shipped_order
    completed_order  = create_completed_order   # completed is final: no return any more
    requested_order  = create_delivered_order.tap { |order| create_return_request(order) }

    [ shipped_order, completed_order, requested_order ].each do |order|
      get order_path(order)

      assert_select "a[href=?]", new_order_return_request_path(order), count: 0
    end
  end

  test "order with a return request shows the Pengembalian barang section" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).update!(description: "Layar pecah di sudut")

    get order_path(delivered_order)

    assert_select "h2", text: /Pengembalian barang/
    assert_select "body", text: /Menunggu persetujuan admin\./
    assert_select "body", text: /Barang rusak/
    assert_select "body", text: /Layar pecah di sudut/
  end

  test "admin internal note is never shown to the customer" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).update_columns(internal_note: "RAHASIA-INTERNAL-ADMIN")

    get order_path(delivered_order)

    assert_response :success
    assert_no_match(/RAHASIA-INTERNAL-ADMIN/, response.body)
  end

  test "order without a return request does not show the Pengembalian barang section" do
    delivered_order = create_delivered_order

    get order_path(delivered_order)

    assert_select "h2", text: /Pengembalian barang/, count: 0
  end

  test "canceled return request is not shown and the request link reappears" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order, status: :canceled)

    get order_path(delivered_order)

    assert_select "h2", text: /Pengembalian barang/, count: 0
    assert_select "a[href=?]", new_order_return_request_path(delivered_order)
  end

  # ---- admin decisions and cancellation on the order page (return stage 3) ----

  def cancel_return_button_present?(order)
    css_select("form[action='#{cancel_order_return_request_path(order)}']").any? &&
      css_select("button, input[type=submit]").any? { |el| el.text.to_s.include?("Batalkan permintaan") || el["value"].to_s.include?("Batalkan permintaan") }
  end

  test "requested request shows the Batalkan permintaan button" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order)

    get order_path(delivered_order)

    assert cancel_return_button_present?(delivered_order)
    assert_select "body", text: /Menunggu persetujuan/
  end

  test "approved request shows the Batalkan permintaan button" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).approve

    get order_path(delivered_order)

    assert cancel_return_button_present?(delivered_order)
  end

  test "rejected request does not show the Batalkan permintaan button" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).reject(admin_note: "Foto tidak jelas")

    get order_path(delivered_order)

    assert_not cancel_return_button_present?(delivered_order)
  end

  test "approved request shows the ship-back deadline and the store note" do
    delivered_order = create_delivered_order
    return_request   = create_return_request(delivered_order)
    return_request.approve(admin_note: "Kirim ke gudang Bandung")

    get order_path(delivered_order)

    deadline = return_request.reload.ship_back_deadline.strftime("%d-%m-%Y %H:%M")
    assert_select "body", text: /Permintaan disetujui\. Kirim barang kembali sebelum #{Regexp.escape(deadline)}\./
    assert_select "body", text: /Catatan toko/
    assert_select "body", text: /Kirim ke gudang Bandung/
    assert_select "body", text: /Disetujui/
  end

  test "rejected request shows the rejection reason and does not offer resubmission" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).reject(admin_note: "Foto tidak menunjukkan kerusakan")

    get order_path(delivered_order)

    assert_select "body", text: /Permintaan ditolak\./
    assert_select "body", text: /Foto tidak menunjukkan kerusakan/
    assert_select "a[href=?]", new_order_return_request_path(delivered_order), count: 0
  end

  test "request without an admin note does not show the Catatan toko label" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).approve

    get order_path(delivered_order)

    assert_no_match(/Catatan toko/, response.body)
  end

  test "internal note does not leak after approval or rejection" do
    approved_order = create_delivered_order
    create_return_request(approved_order).approve(admin_note: "Silakan kirim", internal_note: "RAHASIA-SETUJU-ADMIN")
    rejected_order = create_delivered_order
    create_return_request(rejected_order).reject(admin_note: "Ditolak", internal_note: "RAHASIA-TOLAK-ADMIN")

    [ approved_order, rejected_order ].each do |order|
      get order_path(order)

      assert_response :success
      assert_no_match(/RAHASIA-/, response.body)
    end
  end

  # ---- ship-back tracking number on the order page (return stage 4) ----

  # a button can be <button>text</button> or <input type=submit value="text">
  def button_present?(text)
    css_select("button, input[type=submit]").any? { |el| el.text.to_s.include?(text) || el["value"].to_s.include?(text) }
  end

  def tracking_form_present?(order)
    css_select("form[action='#{ship_back_order_return_request_path(order)}']").any?
  end

  test "approved request shows the tracking form with all couriers" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order).approve

    get order_path(delivered_order)

    assert tracking_form_present?(delivered_order)
    Order::COURIERS.each { |courier| assert_select "select[name=return_courier] option[value=?]", courier }
    assert_select "input[name=return_tracking_number]"
    assert button_present?("Kirim resi"), "the Kirim resi button must be present"
  end

  test "requested request does not show the tracking form" do
    delivered_order = create_delivered_order
    create_return_request(delivered_order)

    get order_path(delivered_order)

    assert_not tracking_form_present?(delivered_order)
  end

  test "shipped_back request shows courier and tracking number without a form or cancel button" do
    delivered_order = create_delivered_order
    return_request = create_return_request(delivered_order)
    return_request.approve
    return_request.ship_back(courier: "SiCepat", tracking_number: "SCP998877")

    get order_path(delivered_order)

    assert_select "body", text: /Barang sedang dikirim balik\. Menunggu toko memeriksa\./
    assert_select "body", text: /SiCepat/
    assert_select "body", text: /SCP998877/
    assert_not tracking_form_present?(delivered_order)
    assert_not cancel_return_button_present?(delivered_order)
  end

  # ---- final inspection status on the customer page (return stage 5) ----

  def assert_no_customer_actions(order)
    assert_not cancel_return_button_present?(order), "the Batalkan permintaan button must not be present"
    assert_not tracking_form_present?(order), "the tracking form must not be present"
    assert_select "a[href=?]", new_order_return_request_path(order), count: 0
  end

  test "item in good condition: customer sees the refund, the store note, and the Pengembalian dana section" do
    order = create_delivered_order
    create_shipped_back_return(order).accept(admin_note: "Barang dalam kondisi baik")

    get order_path(order)

    assert_select "body", text: /Barang diterima\. Dana dikembalikan lewat refund\./
    assert_select "body", text: /Catatan toko/
    assert_select "body", text: /Barang dalam kondisi baik/
    assert_select "h2", text: /Pengembalian dana/
    assert_no_customer_actions(order)
  end

  test "item not in good condition: customer is told the item was inspected and rejected, not that it never arrived" do
    order = create_delivered_order
    create_shipped_back_return(order).reject_item(admin_note: "Layar retak karena jatuh")

    get order_path(order)

    assert_select "body", text: /Barang sudah diperiksa dan dinyatakan tidak layak\./
    assert_select "body", text: /Layar retak karena jatuh/
    assert_no_match(/tidak sampai/i, response.body)
    assert_no_match(/Dana dikembalikan/, response.body)
    assert_no_customer_actions(order)
  end

  test "item not received: customer is told the package never arrived, without the words inspected or not in good condition" do
    order = create_delivered_order
    create_shipped_back_return(order).mark_not_received(admin_note: "Paket tidak pernah tiba di gudang")

    get order_path(order)

    assert_select "body", text: /Barang tidak sampai ke toko\./
    assert_select "body", text: /Paket tidak pernah tiba di gudang/
    assert_no_match(/diperiksa/i, response.body)
    assert_no_match(/tidak layak/i, response.body)
    assert_no_match(/Dana dikembalikan/, response.body)
    assert_no_customer_actions(order)
  end

  test "internal note does not leak in any of the three final inspection statuses" do
    { accept: "RAHASIA-LAYAK", reject_item: "RAHASIA-TIDAK-LAYAK", mark_not_received: "RAHASIA-TIDAK-SAMPAI" }.each do |decision, secret|
      order = create_delivered_order
      create_shipped_back_return(order).public_send(decision, admin_note: "Catatan untuk pelanggan", internal_note: secret)

      get order_path(order)

      assert_response :success
      assert_no_match(/#{secret}/, response.body, "internal note leaked for #{decision}")
    end
  end

  # ---- expired return request (return stage 6) ----

  test "expired request shows its text without action buttons or a resubmit link" do
    order = create_delivered_order
    return_request = create_return_request(order)
    return_request.approve(admin_note: "Silakan kirim", internal_note: "RAHASIA-KEDALUWARSA")
    travel_to(return_request.reload.ship_back_deadline + 1.hour) { return_request.expire }

    get order_path(order)

    assert_response :success
    assert_select "body", text: /Permintaan kedaluwarsa karena barang tidak dikirim balik sebelum batas waktu\./
    assert_select "body", text: /Kedaluwarsa/
    assert_not cancel_return_button_present?(order)
    assert_not tracking_form_present?(order)
    assert_select "a[href=?]", new_order_return_request_path(order), count: 0
    assert_no_match(/RAHASIA-KEDALUWARSA/, response.body)
  end

  # ---- order history pagination (Week 21, Day 3): a buyer with years of orders must not load them all ----

  def create_orders_for_history(count)
    count.times { create_order(user: @user, product: @product, status: :completed) }
  end

  test "order history shows 10 orders per page" do
    create_orders_for_history(12) # plus @order from setup: 13 in total

    get orders_path
    assert_response :success
    assert_select ".order-card", 10

    get orders_path(page: 2)
    assert_select ".order-card", 3
  end

  test "order history links to the next page only when there is one" do
    get orders_path
    assert_select "a[href=?]", orders_path(page: 2), count: 0

    create_orders_for_history(10)
    get orders_path
    assert_select "a[href=?]", orders_path(page: 2)
  end

  test "order history keeps newest first across pages without repeating an order" do
    create_orders_for_history(12)

    get orders_path
    first_page = css_select(".order-card").map { |card| card["href"] }
    get orders_path(page: 2)
    second_page = css_select(".order-card").map { |card| card["href"] }

    assert_empty first_page & second_page, "an order appeared on both pages"
    assert_equal first_page.first, order_path(Order.where(user: @user).order(created_at: :desc, id: :desc).first)
  end
end
