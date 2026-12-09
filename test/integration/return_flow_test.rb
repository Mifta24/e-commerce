require "test_helper"

# The return flow from start to finish over HTTP, with two alternating sessions (customer and admin).
class ReturnFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  setup do
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 2) # stock after checkout
    @order    = create_order(user: @customer, product: @product, status: :shipped)
    @order.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                            external_id: "ch_flow1", paid_at: 2.days.ago)
  end

  def switch_to(user)
    sign_out
    sign_in_as user
  end

  def photo_upload
    Rack::Test::UploadedFile.new(StringIO.new(PNG), "image/png", original_filename: "bukti.png")
  end

  # the customer receives the goods and requests a return; the admin approves; the customer ships it back
  def reach_shipped_back
    switch_to @customer
    patch receive_order_path(@order)
    assert @order.reload.completed?

    post order_return_request_path(@order),
         params: { return_request: { reason: "Barang rusak", description: "Layar pecah", photos: [ photo_upload ] } }
    return_request = ReturnRequest.find_by!(order: @order)
    assert return_request.requested?

    switch_to @admin
    patch approve_admin_return_request_path(return_request), params: { admin_note: "Silakan kirim ke gudang" }
    assert return_request.reload.approved?

    switch_to @customer
    patch ship_back_order_return_request_path(@order), params: { return_courier: "JNE", return_tracking_number: "BALIK123" }
    assert return_request.reload.shipped_back?
    get order_path(@order)
    assert_match(/Barang sedang dikirim balik/, response.body)

    return_request
  end

  test "full flow: a fit item restores stock, creates a refund, and removes the order from sales" do
    return_request = reach_shipped_back
    assert_includes Order.sold, @order, "before inspection, the order still counts as a sale"

    switch_to @admin
    get admin_order_path(@order)
    assert_select "body", text: /BALIK123/

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      patch accept_admin_return_request_path(return_request), params: { admin_note: "Barang layak", internal_note: "RAHASIA-ALUR" }
    end

    assert return_request.reload.accepted?
    assert_equal 3, @product.reload.stock, "stock increases by the ordered quantity"
    refund = Refund.find_by!(order: @order)
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal refund, return_request.refund
    assert_enqueued_with(job: SubmitRefundJob, args: [ refund.id ])
    assert @order.reload.returned?, "an accepted return marks the order as returned"

    assert_not_includes Order.sold, @order, "a refunded order is no longer a sale"
    get admin_root_path
    revenue, order_count = css_select(".stat-card__value").first(2).map { |el| el.text.strip }
    assert_equal "Rp0", revenue
    assert_equal "0", order_count

    switch_to @customer
    get order_path(@order)
    assert_select ".badge", text: "Dikembalikan"
    assert_match(/Barang diterima\. Dana dikembalikan lewat refund\./, response.body)
    assert_match(/Pengembalian dana/, response.body)
    assert_no_match(/RAHASIA-ALUR/, response.body)
  end

  test "full flow: an item that never arrived closes the request with no stock and no refund" do
    return_request = reach_shipped_back

    switch_to @admin
    assert_no_enqueued_jobs only: SubmitRefundJob do
      patch not_received_admin_return_request_path(return_request), params: { admin_note: "Paket tidak pernah tiba" }
    end

    assert return_request.reload.not_received?
    assert_equal 2, @product.reload.stock
    assert_equal 0, Refund.count
    assert_includes Order.sold, @order, "without a refund, the order remains a sale"

    switch_to @customer
    get order_path(@order)
    assert_match(/Barang tidak sampai ke toko\./, response.body)
    assert_no_match(/diperiksa/i, response.body)
  end

  test "full flow: an unfit item closes the request with no stock and no refund" do
    return_request = reach_shipped_back

    switch_to @admin
    patch reject_item_admin_return_request_path(return_request), params: { admin_note: "Layar retak karena jatuh" }

    assert return_request.reload.item_rejected?
    assert_equal 2, @product.reload.stock
    assert_equal 0, Refund.count
    assert_includes Order.sold, @order

    switch_to @customer
    get order_path(@order)
    assert_match(/dinyatakan tidak layak/, response.body)
  end

  test "a request that has been decided cannot be re-decided by the admin or canceled by the customer" do
    return_request = reach_shipped_back
    switch_to @admin
    patch accept_admin_return_request_path(return_request), params: { admin_note: "Barang layak" }

    patch not_received_admin_return_request_path(return_request), params: { admin_note: "Berubah pikiran" }
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]

    switch_to @customer
    patch cancel_order_return_request_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]

    assert return_request.reload.accepted?
    assert_equal 3, @product.reload.stock
    assert_equal 1, Refund.count
  end
end
