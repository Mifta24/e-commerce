require "test_helper"

class OrderTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  # a waiting gateway payment, together with its charge in the fake gateway
  def create_waiting_charge
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
  end

  test "cancel cancels the waiting payment and its charge at the gateway" do
    create_waiting_charge

    assert @order.cancel

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
  end

  test "cancel restores the product stock" do
    create_waiting_charge

    @order.cancel

    assert_equal 4, @product.reload.stock
  end

  test "cancel still succeeds even when the gateway fails to cancel the charge" do
    create_waiting_charge
    failing_gateway = Class.new do
      def cancel_charge(*)
        raise Gateway::Error, "gateway down"
      end
    end.new

    assert @order.cancel(gateway: failing_gateway)

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.unpaid?, "the charge at the gateway remains; handled through a refund if it is paid later"
  end

  test "canceling an order without a gateway payment does not call the gateway at all" do
    forbidden_gateway = Class.new do
      def cancel_charge(*)
        raise "must not be called"
      end
    end.new

    assert @order.cancel(gateway: forbidden_gateway)
    assert @order.reload.canceled?
  end

  test "cancelable_by_customer? is true for a new order and an order with a waiting payment" do
    assert @order.cancelable_by_customer?

    create_waiting_charge
    assert @order.reload.cancelable_by_customer?
  end

  test "cancelable_by_customer? is false for a payment being verified by an admin and for a paid order" do
    create_waiting_charge
    @payment.update_columns(status: Payment.statuses[:submitted]) # transfer proof awaiting the admin
    assert_not @order.reload.cancelable_by_customer?

    @payment.update_columns(status: Payment.statuses[:confirmed])
    @order.update!(status: :paid)
    assert_not @order.reload.cancelable_by_customer?
  end

  # ---- refund when a paid order is canceled (stage 5) ----

  def pay_with(channel)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @charge.pay!
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: @charge.external_id, paid_at: Time.current)
    @payment.update_columns(channel: Payment.channels[channel])
    @order.update!(status: :paid)
  end

  test "canceling an order paid through the gateway creates a refund and schedules its submission" do
    pay_with(:gateway)

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      assert @order.cancel
    end

    refund = @payment.refunds.last
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal "Pesanan dibatalkan", refund.reason
    assert @order.reload.canceled?
  end

  test "canceling an order paid by manual transfer creates a refund without contacting the gateway" do
    pay_with(:manual)

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert @order.cancel
    end

    assert @payment.refunds.last.requested?
  end

  test "canceling an unpaid order creates no refund" do
    create_waiting_charge

    assert_no_difference -> { Refund.count } do
      @order.cancel
    end
  end

  test "canceling twice does not create a second refund" do
    pay_with(:gateway)
    @order.cancel

    assert_no_difference -> { Refund.count } do
      assert_not @order.cancel
    end
  end

  # ---- order received (returns stage 1) ----

  def create_shipped_order
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago)
    @order
  end

  test "receive completes a shipped order and records the completion time" do
    create_shipped_order

    assert @order.receive

    assert @order.reload.completed?
    assert_in_delta Time.current, @order.completed_at, 5.seconds
  end

  test "receive does not apply to statuses other than shipped" do
    %i[pending paid canceled].each do |status|
      @order.update!(status: status)

      assert_not @order.receive, "receive must be false for status #{status}"

      assert_equal status.to_s, @order.reload.status
      assert_nil @order.completed_at
    end
  end

  test "receive twice: the second is false and completed_at does not change" do
    create_shipped_order
    @order.receive
    first_completed_at = @order.reload.completed_at

    assert_not @order.receive

    assert_equal first_completed_at, @order.reload.completed_at
  end

  test "complete by an admin sets completed_at" do
    create_shipped_order

    assert @order.complete

    assert @order.reload.completed?
    assert_in_delta Time.current, @order.completed_at, 5.seconds
  end

  test "complete after receive is rejected and does not change completed_at" do
    create_shipped_order
    @order.receive
    first_completed_at = @order.reload.completed_at

    assert_not @order.complete

    assert_equal first_completed_at, @order.reload.completed_at
  end

  test "complete does not apply to an order that has not been shipped" do
    @order.update!(status: :paid)

    assert_not @order.complete

    assert @order.reload.paid?
    assert_nil @order.completed_at
  end

  test "a customer who has received the goods may rate the product" do
    create_shipped_order
    assert_not @user.purchased?(@product)

    @order.receive

    assert @user.purchased?(@product)
  end

  # ---- auto-completion (returns stage 1) ----

  test "auto_completable includes shipped orders shipped more than the limit of days ago" do
    overdue = create_shipped_order
    overdue.update_columns(shipped_at: 8.days.ago)

    assert_includes Order.auto_completable, overdue
  end

  test "auto_completable excludes shipped orders not yet past the limit" do
    not_overdue = create_shipped_order
    not_overdue.update_columns(shipped_at: 6.days.ago)

    assert_not_includes Order.auto_completable, not_overdue
  end

  test "auto_completable excludes shipped orders without shipped_at" do
    @order.update_columns(status: Order.statuses[:shipped], shipped_at: nil)

    assert_not_includes Order.auto_completable, @order
  end

  test "auto_completable excludes paid and completed orders" do
    [ :paid, :completed ].each do |status|
      order = create_order(user: @user, product: @product, status: status)
      order.update_columns(shipped_at: 30.days.ago)

      assert_not_includes Order.auto_completable, order, "status #{status} must not be included"
    end
  end

  # ---- requirements for requesting a return (returns stage 2) ----

  test "return_blocker is nil for a completed, paid order within the time limit" do
    assert_nil create_completed_order.return_blocker
  end

  test "return_blocker rejects an order that has not been received" do
    %i[pending paid canceled].each do |status|
      @order.update!(status: status)
      assert_equal "Pesanan belum diterima.", @order.return_blocker, "status #{status}"
    end

    create_shipped_order
    assert_equal "Pesanan belum diterima.", @order.return_blocker
  end

  test "return_blocker rejects an old completed order whose completed_at is empty" do
    order = create_completed_order
    order.update_columns(completed_at: nil)

    assert_equal "Pesanan belum diterima.", order.return_blocker
  end

  test "return_blocker rejects an order past the time limit" do
    order = create_completed_order(completed_at: 8.days.ago)

    assert_equal "Batas pengajuan pengembalian sudah lewat.", order.return_blocker
  end

  test "time limit: up to exactly 7 days is allowed, one second later is rejected" do
    received_at = Time.zone.local(2026, 11, 1, 10, 0, 0)
    order = create_completed_order(completed_at: received_at)

    travel_to(received_at + 7.days - 1.second) { assert_nil order.return_blocker }
    travel_to(received_at + 7.days) { assert_nil order.return_blocker } # exactly 7 days is still allowed
    travel_to(received_at + 7.days + 1.second) do
      assert_equal "Batas pengajuan pengembalian sudah lewat.", order.return_blocker
    end
  end

  test "return_blocker rejects an order without a paid payment" do
    order = create_order(user: @user, product: @product, status: :completed)
    order.update!(completed_at: 1.day.ago)

    assert_equal "Pesanan ini tidak punya pembayaran yang lunas.", order.return_blocker
  end

  test "return_blocker rejects when the money has been or is being refunded" do
    %i[requested succeeded].each do |status|
      order = create_completed_order
      Refund.request!(payment: order.payments.confirmed.first, reason: "Uji").update!(status: status)

      assert_equal "Dana pesanan ini sudah dikembalikan atau sedang diproses.", order.return_blocker,
                   "refund #{status} must block"
    end
  end

  test "a failed refund does not block a request" do
    order = create_completed_order
    Refund.request!(payment: order.payments.confirmed.first, reason: "Uji").update!(status: :failed)

    assert_nil order.return_blocker
  end

  test "return_blocker rejects an order that already has a request" do
    order = create_completed_order
    create_return_request(order)

    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", order.return_blocker
  end

  test "a canceled request does not block a new request" do
    order = create_completed_order
    create_return_request(order, status: :canceled)

    assert_nil order.return_blocker
  end

  test "return_blocker reports the first failing requirement in order" do
    order = create_order(user: @user, product: @product, status: :paid) # not yet received and not yet paid

    assert_equal "Pesanan belum diterima.", order.return_blocker
  end

  # ---- delivered status (pesanan sampai, Task 1) ----

  test "delivered is status 6 and old values keep their numbers" do
    expected = { "pending" => 0, "paid" => 1, "shipped" => 2, "completed" => 3,
                 "canceled" => 4, "returned" => 5, "delivered" => 6 }

    assert_equal expected, Order.statuses
  end

  test "sold includes delivered orders" do
    order = create_delivered_order

    assert_includes Order.sold, order
  end

  # ---- sales reports exclude refunded orders (returns stage 5, Task 3) ----

  test "sold includes paid, shipped, and completed orders that are not refunded" do
    %i[paid shipped completed].each do |status|
      order = create_completed_order
      order.update_columns(status: Order.statuses[status])

      assert_includes Order.sold, order, "status #{status} must be counted"
    end
  end

  test "sold excludes an order with a requested refund" do
    order = create_completed_order
    create_refund(order, status: :requested)

    assert_not_includes Order.sold, order
  end

  test "sold excludes an order with a succeeded refund" do
    order = create_completed_order
    create_refund(order, status: :succeeded)

    assert_not_includes Order.sold, order
  end

  test "sold still includes an order with a failed refund" do
    order = create_completed_order
    create_refund(order, status: :failed)

    assert_includes Order.sold, order
  end

  test "an order with a failed refund followed by a requested refund is not counted" do
    order = create_completed_order
    create_refund(order, status: :failed)
    create_refund(order, status: :requested)

    assert_not_includes Order.sold, order
  end

  test "one order's refund does not exclude another order" do
    refunded = create_completed_order
    intact   = create_completed_order
    create_refund(refunded)

    assert_not_includes Order.sold, refunded
    assert_includes Order.sold, intact
  end

  test "sold excludes a canceled order even without a refund" do
    order = create_completed_order
    order.update_columns(status: Order.statuses[:canceled])

    assert_not_includes Order.sold, order
  end

  test "sold can still be chained with within_days and summing the total" do
    intact   = create_completed_order
    refunded = create_completed_order
    refunded.update_columns(total: 70_000)
    create_refund(refunded)

    period = Order.sold.within_days(30)

    assert_includes period, intact
    assert_not_includes period, refunded
    assert_equal 10_000, period.sum(:total)
  end

  test "daily_sales does not count refunded orders" do
    create_completed_order
    refunded = create_completed_order
    refunded.update_columns(total: 70_000)
    create_refund(refunded)

    today = Order.daily_sales(7).last

    assert_equal 10_000, today[:total]
    assert_equal 1, today[:count]
  end
end
