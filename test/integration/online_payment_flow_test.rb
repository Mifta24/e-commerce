require "test_helper"

# Full flow without internal mocks: shop -> gateway page -> callback job -> callback receiver -> order paid.
# The only thing replaced is the "HTTP wire" (FakeGateway.transport): its payload is sent to this
# same application through the test session, not over a real network.
class OnlinePaymentFlowTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
    @original_transport = FakeGateway.transport
    @deliveries = []
    sign_in_as @user
  end

  teardown do
    FakeGateway.transport = @original_transport
  end

  # Fake wire: throws the callback at the receiver. A 2xx reply from the receiver = Net::HTTPOK,
  # anything else = error, exactly as a real gateway would see it.
  def connect_to_receiver(fail_first: 0)
    FakeGateway.transport = lambda do |_url, body, headers|
      @deliveries << body
      if @deliveries.size <= fail_first
        Net::HTTPServiceUnavailable.new("1.1", "503", "Service Unavailable")
      else
        post webhooks_payments_path, params: body, headers: headers
        response.successful? ? Net::HTTPOK.new("1.1", "200", "OK") : Net::HTTPInternalServerError.new("1.1", "500", "Error")
      end
    end
  end

  def pay_at_gateway
    post order_online_payment_path(@order)
    follow_redirect!                       # the pay page of the fake gateway
    assert_select "button", text: /Bayar Rp/
    patch request.path                     # the customer presses the pay button at the gateway
  end

  test "the customer pays online: the callback arrives and the order becomes paid" do
    connect_to_receiver

    pay_at_gateway
    assert @order.reload.pending?, "before the callback arrives, the order is not yet paid"

    perform_enqueued_jobs                  # the gateway sends the callback

    assert @order.reload.paid?
    assert @order.latest_payment.confirmed?
    assert_not_nil @order.latest_payment.paid_at

    get order_path(@order)
    assert_select "body", text: /Pembayaran sudah dikonfirmasi/
  end

  test "the receiver fails at first: the gateway resends and the order is paid exactly once" do
    connect_to_receiver(fail_first: 1)

    pay_at_gateway
    perform_enqueued_jobs                  # attempt 1: answered with 503 -> the job reschedules
    assert @order.reload.pending?

    perform_enqueued_jobs                  # attempt 2: succeeds

    assert_equal 2, @deliveries.size
    assert @order.reload.paid?
  end

  test "the gateway sends the same callback again: nothing changes" do
    connect_to_receiver
    pay_at_gateway
    perform_enqueued_jobs
    paid_at = @order.latest_payment.paid_at

    FakeGateway::DeliverWebhookJob.perform_later(FakeGateway::Charge.last.id, "payment.paid")
    perform_enqueued_jobs

    assert_equal 2, @deliveries.size
    assert_equal paid_at, @order.reload.latest_payment.paid_at
    assert @order.paid?
  end
end
