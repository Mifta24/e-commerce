require "test_helper"

class PaymentTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  test "a gateway payment is valid without proof and sender" do
    payment = Payment.new(order: @order, channel: :gateway, status: :waiting, amount: 10_000)
    assert payment.valid?
  end

  test "a manual payment still requires proof and sender" do
    payment = Payment.new(order: @order, amount: 10_000)

    refute payment.valid?
    assert payment.errors.key?(:proof)
    assert payment.errors.key?(:sender_name)
  end

  test "settle! writes an audit entry from the system, not from a person" do
    payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_audit")

    assert_difference -> { AuditLog.count }, 1 do
      payment.settle!
    end

    log = AuditLog.last
    assert_equal "payment.settled", log.action
    assert_nil log.actor
    assert_equal payment, log.auditable
    assert_equal "gateway", log.details["source"]
  end

  test "settle! confirms the payment and marks the order as paid" do
    payment = Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000)

    payment.settle!

    payment.reload
    assert payment.confirmed?
    assert_not_nil payment.paid_at
    assert @order.reload.paid?
  end

  test "the database rejects two waiting payments for one order" do
    Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_a")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_b")
    end
  end

  test "the database rejects a duplicate external_id, while nil may repeat" do
    Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: "ch_same")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_same")
    end

    assert_nothing_raised do
      Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: nil)
      Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: nil)
    end
  end

  # a gateway double that answers with whatever pay_url the test wants
  def gateway_answering(pay_url)
    Class.new do
      define_method(:create_charge) { |_payment, return_url:| Gateway::Charge.new(external_id: "ch_#{SecureRandom.hex(4)}", pay_url: pay_url) }
      def cancel_charge(_payment) = nil
    end.new
  end

  test "start_gateway_payment! refuses an unsafe pay url: the payment fails and the url is never stored" do
    [ "https://evil.example/pay", "javascript:alert(1)", "//evil.example/pay" ].each do |url|
      order = create_order(user: @user, product: @product, status: :pending)

      error = assert_raises(Gateway::Error) do
        Payment.start_gateway_payment!(order: order, return_url: "http://www.example.com/orders/1", gateway: gateway_answering(url))
      end

      payment = order.payments.sole
      assert payment.failed?, "payment must fail for #{url}"
      assert_nil payment.pay_url, "#{url} must not be stored"
      assert_match(/Gagal membuat tagihan/, error.message)
    end
  end

  test "start_gateway_payment! creates a waiting payment with an id and a pay url" do
    payment = Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1")

    assert payment.persisted?
    assert payment.gateway?
    assert payment.waiting?
    assert_equal @order.total, payment.amount
    assert_match(/\Ach_/, payment.external_id)
    assert_equal "/fake_gateway/charges/#{payment.external_id}", payment.pay_url
  end

  test "start_gateway_payment! cancels a charge returned after the order was canceled" do
    gateway = Class.new(Gateway::Fake) do
      def create_charge(payment, return_url:)
        charge = super
        payment.order.cancel(gateway: self)
        charge
      end
    end.new

    assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: gateway)
    end

    payment = @order.payments.sole
    assert @order.reload.canceled?
    assert payment.canceled?
    assert_nil payment.pay_url
    assert FakeGateway::Charge.find_by!(external_id: payment.external_id).canceled?
  end

  test "start_gateway_payment! preserves cancellation when the gateway fails" do
    gateway = Class.new(Gateway::Fake) do
      def create_charge(payment, return_url:)
        payment.order.cancel(gateway: self)
        raise Gateway::Error, "gateway down"
      end
    end.new

    error = assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: gateway)
    end

    payment = @order.payments.sole
    assert @order.reload.canceled?
    assert payment.canceled?
    assert_nil payment.pay_url
    assert_nil payment.failure_reason
    assert_equal "Gagal membuat tagihan di gateway", error.message
  end

  test "start_gateway_payment! marks the payment failed when the gateway fails, after which the order can be paid again" do
    dead_gateway = Class.new do
      def create_charge(*, **)
        raise Gateway::Error, "gateway down"
      end
    end.new

    assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: dead_gateway)
    end

    payment = @order.payments.last
    assert payment.failed?
    assert payment.failure_reason.present?
    assert @order.reload.awaiting_payment?
  end

  test "start_gateway_payment! marks the payment failed for any gateway error and does not leak its message" do
    network_error_gateway = Class.new do
      def create_charge(*, **)
        raise Errno::ECONNREFUSED, "internal secret 10.0.0.5"
      end
    end.new

    error = assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: network_error_gateway)
    end

    payment = @order.payments.last
    assert payment.failed?
    assert_equal "Gagal membuat tagihan di gateway", error.message
    assert_not_includes error.message, "internal secret"
    assert_not_includes payment.failure_reason, "internal secret"
    assert @order.reload.awaiting_payment?
  end

  test "start_gateway_payment! marks the payment failed when the gateway result cannot be saved" do
    Payment.create!(order: create_order(user: @user, product: @product, status: :pending),
                    channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_already_used")

    duplicate_id_gateway = Class.new do
      def create_charge(*, **)
        Gateway::Charge.new(external_id: "ch_already_used", pay_url: "/fake_gateway/charges/ch_already_used")
      end
    end.new

    assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: duplicate_id_gateway)
    end

    assert @order.payments.last.failed?
    assert @order.reload.awaiting_payment?
  end
end
