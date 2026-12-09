require "test_helper"

# Refund through the fake gateway from start to finish: the tester tells the gateway to refuse refunds,
# the admin cancels a paid order, the refund fails, then the tester lets refunds through and the admin retries.
# As in OnlinePaymentFlowTest, only the "HTTP wire" (FakeGateway.transport) is replaced.
class GatewayRefundFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order    = create_order(user: @customer, product: @product, status: :pending)
    @original_transport = FakeGateway.transport
    FakeGateway.transport = lambda do |_url, body, headers|
      post webhooks_payments_path, params: body, headers: headers
      response.successful? ? Net::HTTPOK.new("1.1", "200", "OK") : Net::HTTPInternalServerError.new("1.1", "500", "Error")
    end
  end

  teardown do
    FakeGateway.transport = @original_transport
  end

  # runs jobs until the queue is empty, including jobs enqueued by other jobs (refund -> callback)
  def drain_jobs
    perform_enqueued_jobs while enqueued_jobs.any?
  end

  def charge = FakeGateway::Charge.find_by!(external_id: @order.latest_payment.external_id)

  test "a refused refund fails, and a retry after the gateway accepts refunds succeeds" do
    sign_in_as @customer
    post order_online_payment_path(@order)
    follow_redirect!
    patch request.path # pay at the gateway
    drain_jobs
    assert @order.reload.paid?

    # the tester sets the gateway to refuse the next refund
    patch refund_outcome_fake_gateway_charge_path(charge.external_id), params: { refund_outcome: "failed" }

    sign_out
    sign_in_as @admin
    patch cancel_admin_order_path(@order)
    drain_jobs

    refund = @order.refunds.sole
    assert refund.failed?, "the gateway refused the refund"
    get admin_order_path(@order)
    assert_select "button", text: "Ulangi refund"

    # the tester lets refunds through again, and the admin retries
    patch refund_outcome_fake_gateway_charge_path(charge.external_id), params: { refund_outcome: "succeeded" }
    post retry_admin_refund_path(refund)
    drain_jobs

    assert refund.reload.failed?, "the failed attempt is kept as history"
    retried = @order.refunds.order(:id).last
    assert_not_equal refund, retried
    assert retried.succeeded?
  end
end
