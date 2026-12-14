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

  test "receive does not apply to statuses other than shipped and delivered" do
    %i[pending paid completed canceled returned].each do |status|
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

  # ---- finishing a delivered order, held back by a return (pesanan sampai, Task 3) ----

  IN_PROGRESS = %i[requested approved shipped_back].freeze
  ENDED_WITHOUT_REFUND = %i[canceled rejected item_rejected not_received expired].freeze

  test "receive finishes a delivered order and records the completion time" do
    order = create_delivered_order(user: @user, product: @product)

    assert order.receive

    assert order.reload.completed?
    assert_in_delta Time.current, order.completed_at, 5.seconds
  end

  test "complete finishes a delivered order" do
    order = create_delivered_order(user: @user, product: @product)

    assert order.complete

    assert order.reload.completed?
  end

  test "receive and complete are false while a return is in progress" do
    IN_PROGRESS.each do |status|
      order = create_delivered_order(user: @user, product: @product)
      create_return_request(order, status: status)

      assert_not order.receive, "receive must be false with a #{status} return"
      assert_not order.complete, "complete must be false with a #{status} return"
      assert order.reload.delivered?, "order must stay delivered with a #{status} return"
      assert_nil order.completed_at
    end
  end

  test "complete is false when a return started after the job loaded the order" do
    order = create_delivered_order(user: @user, product: @product, delivered_at: 4.days.ago)
    loaded = Order.auto_completable.find(order.id)   # what the job holds in memory
    create_return_request(order, status: :requested) # the customer files a return meanwhile

    assert_not loaded.complete

    assert order.reload.delivered?
    assert_nil order.completed_at
  end

  test "receive works again once the return has ended without a refund" do
    ENDED_WITHOUT_REFUND.each do |status|
      order = create_delivered_order(user: @user, product: @product)
      create_return_request(order, status: status)

      assert order.receive, "receive must work after a #{status} return"
      assert order.reload.completed?
    end
  end

  test "completable? is true for shipped and delivered orders without a running return" do
    assert create_shipped_order.completable?
    assert create_delivered_order(user: @user, product: @product).completable?

    ENDED_WITHOUT_REFUND.each do |status|
      order = create_delivered_order(user: @user, product: @product)
      create_return_request(order, status: status)
      assert order.completable?, "completable? must be true after a #{status} return"
    end
  end

  test "completable? is false for other statuses and while a return is in progress" do
    %i[pending paid completed canceled returned].each do |status|
      @order.update_columns(status: Order.statuses[status])
      assert_not @order.completable?, "status #{status}"
    end

    IN_PROGRESS.each do |status|
      order = create_delivered_order(user: @user, product: @product)
      create_return_request(order, status: status)
      assert_not order.completable?, "return #{status}"
    end
  end

  test "a customer who has received the goods may rate the product" do
    create_shipped_order
    assert_not @user.purchased?(@product)

    @order.receive

    assert @user.purchased?(@product)
  end

  # ---- auto-completion (returns stage 1) ----

  # shipped and never marked delivered: 5 days after shipping. delivered: 3 days after delivery.

  test "auto_completable includes shipped orders shipped more than 5 days ago" do
    overdue = create_shipped_order
    overdue.update_columns(shipped_at: 6.days.ago)

    assert_includes Order.auto_completable, overdue
  end

  test "auto_completable excludes shipped orders shipped less than 5 days ago" do
    not_overdue = create_shipped_order
    not_overdue.update_columns(shipped_at: 4.days.ago)

    assert_not_includes Order.auto_completable, not_overdue
  end

  test "auto_completable includes delivered orders delivered more than 3 days ago" do
    overdue = create_delivered_order(user: @user, product: @product, delivered_at: 4.days.ago)

    assert_includes Order.auto_completable, overdue
  end

  test "auto_completable excludes delivered orders delivered less than 3 days ago" do
    not_overdue = create_delivered_order(user: @user, product: @product, delivered_at: 2.days.ago)

    assert_not_includes Order.auto_completable, not_overdue
  end

  test "a delivered order is judged by delivered_at, not by how long ago it was shipped" do
    order = create_delivered_order(user: @user, product: @product, delivered_at: 1.day.ago)
    order.update_columns(shipped_at: 10.days.ago)

    assert_not_includes Order.auto_completable, order
  end

  test "auto_completable limit for delivered orders: exactly 3 days is not yet, one second later is" do
    delivered_at = Time.zone.local(2026, 11, 1, 10, 0, 0)
    order = create_delivered_order(user: @user, product: @product, delivered_at: delivered_at)

    travel_to(delivered_at + 3.days - 1.second) { assert_not_includes Order.auto_completable, order }
    travel_to(delivered_at + 3.days + 1.second) { assert_includes Order.auto_completable, order }
  end

  test "auto_completable excludes delivered orders without delivered_at" do
    order = create_delivered_order(user: @user, product: @product, delivered_at: 10.days.ago)
    order.update_columns(delivered_at: nil)

    assert_not_includes Order.auto_completable, order
  end

  test "auto_completable skips overdue orders with a return in progress" do
    IN_PROGRESS.each do |status|
      order = create_delivered_order(user: @user, product: @product, delivered_at: 10.days.ago)
      create_return_request(order, status: status)

      assert_not_includes Order.auto_completable, order, "a #{status} return must hold the order back"
    end
  end

  test "auto_completable includes overdue orders whose return ended without a refund" do
    ENDED_WITHOUT_REFUND.each do |status|
      order = create_delivered_order(user: @user, product: @product, delivered_at: 10.days.ago)
      create_return_request(order, status: status)

      assert_includes Order.auto_completable, order, "a #{status} return must not hold the order back"
    end
  end

  test "auto_completable does not repeat an order that has several return requests" do
    order = create_delivered_order(user: @user, product: @product, delivered_at: 10.days.ago)
    create_return_request(order, status: :canceled)
    create_return_request(order, status: :rejected)

    assert_equal 1, Order.auto_completable.where(id: order.id).count
  end

  test "auto_completable excludes shipped orders without shipped_at" do
    @order.update_columns(status: Order.statuses[:shipped], shipped_at: nil)

    assert_not_includes Order.auto_completable, @order
  end

  test "auto_completable excludes every other status, however old" do
    %i[pending paid completed canceled returned].each do |status|
      order = create_order(user: @user, product: @product, status: status)
      order.update_columns(shipped_at: 30.days.ago, delivered_at: 30.days.ago)

      assert_not_includes Order.auto_completable, order, "status #{status} must not be included"
    end
  end

  # ---- requirements for requesting a return (returns stage 2; reworked in pesanan sampai, Task 4) ----
  # A return can only be requested from a delivered order. Completed is final, and there is no time window any more.

  test "return_blocker is nil for a delivered, paid order" do
    assert_nil create_delivered_order(user: @user, product: @product).return_blocker
  end

  test "return_blocker rejects every status except delivered" do
    %i[pending paid shipped completed canceled returned].each do |status|
      order = create_delivered_order(user: @user, product: @product)
      order.update_columns(status: Order.statuses[status], completed_at: (Time.current if status == :completed))

      assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", order.return_blocker, "status #{status}"
    end
  end

  test "return_blocker rejects a delivered order whose delivered_at is empty" do
    order = create_delivered_order(user: @user, product: @product)
    order.update_columns(delivered_at: nil)

    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", order.return_blocker
  end

  test "return_blocker has no time window: a delivered order stays returnable however old" do
    order = create_delivered_order(user: @user, product: @product, delivered_at: 60.days.ago)

    assert_nil order.return_blocker
  end

  test "return_blocker rejects an order without a paid payment" do
    order = create_delivered_order(user: @user, product: @product)
    order.payments.delete_all

    assert_equal "Pesanan ini tidak punya pembayaran yang lunas.", order.return_blocker
  end

  test "return_blocker rejects when the money has been or is being refunded" do
    %i[requested succeeded].each do |status|
      order = create_delivered_order(user: @user, product: @product)
      Refund.request!(payment: order.payments.confirmed.first, reason: "Uji").update!(status: status)

      assert_equal "Dana pesanan ini sudah dikembalikan atau sedang diproses.", order.return_blocker,
                   "refund #{status} must block"
    end
  end

  test "a failed refund does not block a request" do
    order = create_delivered_order(user: @user, product: @product)
    Refund.request!(payment: order.payments.confirmed.first, reason: "Uji").update!(status: :failed)

    assert_nil order.return_blocker
  end

  test "return_blocker rejects an order that already has a request" do
    order = create_delivered_order(user: @user, product: @product)
    create_return_request(order)

    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", order.return_blocker
  end

  test "a canceled request does not block a new request" do
    order = create_delivered_order(user: @user, product: @product)
    create_return_request(order, status: :canceled)

    assert_nil order.return_blocker
  end

  test "return_blocker reports the first failing requirement in order" do
    order = create_order(user: @user, product: @product, status: :paid) # not delivered and not yet paid

    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", order.return_blocker
  end

  # ---- deliver: admin marks a shipped order as arrived (pesanan sampai, Task 2) ----

  test "deliver moves a shipped order to delivered and records the time" do
    create_shipped_order

    assert @order.deliver

    assert @order.reload.delivered?
    assert_in_delta Time.current, @order.delivered_at, 5.seconds
  end

  test "deliver is false for every status except shipped and changes nothing" do
    %i[pending paid delivered completed canceled returned].each do |status|
      @order.update_columns(status: Order.statuses[status], delivered_at: nil)

      assert_not @order.deliver, "deliver must be false for status #{status}"
      assert_equal status.to_s, @order.reload.status
      assert_nil @order.delivered_at, "delivered_at must stay empty for status #{status}"
    end
  end

  test "deliver twice: the second is false and delivered_at does not change" do
    create_shipped_order
    @order.deliver
    first_delivered_at = @order.reload.delivered_at

    travel 1.hour do
      assert_not @order.deliver
    end

    assert_equal first_delivered_at, @order.reload.delivered_at
  end

  test "return_deadline is delivered_at plus 3 days, nil without delivered_at" do
    delivered_at = Time.zone.local(2026, 12, 1, 10, 0, 0)
    @order.update_columns(status: Order.statuses[:delivered], delivered_at: delivered_at)

    assert_equal delivered_at + 3.days, @order.return_deadline

    @order.update_columns(delivered_at: nil)
    assert_nil @order.return_deadline
  end

  test "auto_complete_at is 3 days after delivery, 5 days after shipping, nil otherwise" do
    delivered_at = Time.zone.local(2026, 12, 1, 10, 0, 0)
    shipped_at   = Time.zone.local(2026, 11, 28, 9, 0, 0)

    @order.update_columns(status: Order.statuses[:delivered], shipped_at: shipped_at, delivered_at: delivered_at)
    assert_equal delivered_at + 3.days, @order.auto_complete_at

    @order.update_columns(status: Order.statuses[:shipped], delivered_at: nil)
    assert_equal shipped_at + 5.days, @order.auto_complete_at

    @order.update_columns(shipped_at: nil)
    assert_nil @order.auto_complete_at, "shipped without shipped_at"

    @order.update_columns(shipped_at: shipped_at, delivered_at: delivered_at)
    %i[pending paid completed canceled returned].each do |status|
      @order.update_columns(status: Order.statuses[status])
      assert_nil @order.auto_complete_at, "status #{status} has no automatic completion"
    end
  end

  # ---- delivered status (pesanan sampai, Task 1) ----

  # Owner's decision (2026-12-14): delivered sits between shipped and completed, so completed, canceled and
  # returned moved up by one. Only safe because the data is dummy and the database is rebuilt (db:reset).
  test "enum numbers follow the order flow, with delivered between shipped and completed" do
    expected = { "pending" => 0, "paid" => 1, "shipped" => 2, "delivered" => 3,
                 "completed" => 4, "canceled" => 5, "returned" => 6 }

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
