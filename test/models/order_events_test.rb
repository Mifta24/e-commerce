require "test_helper"

# Checks that each order/payment transition calls Notifier with the right kind, and ONLY when the
# transition actually succeeded. We do not test the email content here (order_mailer_test.rb does);
# we only check WHICH email got queued.
#
# ActiveJob::TestCase records queued jobs instead of sending them to Redis.
class OrderEventsTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  # deliver_later queues an ActionMailer::MailDeliveryJob whose first two arguments are
  # the mailer name and the method name, e.g. ["OrderMailer", "order_created", ...].
  # This helper turns the queue into a readable list like ["order_created"].
  def queued_order_emails
    enqueued_jobs
      .select { |job| job[:job] == ActionMailer::MailDeliveryJob && job[:args][0] == "OrderMailer" }
      .map { |job| job[:args][1] }
  end

  # A manual (bank transfer) payment awaiting admin review, the state in which confirm!/reject! are used.
  def create_submitted_payment(order)
    order.payments.create!(channel: :manual, status: :submitted, amount: order.total,
                           sender_name: "Budi", sender_bank: "BCA",
                           proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })
  end

  # --- checkout -------------------------------------------------------------

  # Puts one product in the cart. The block (optional) runs between "add to cart" and "checkout",
  # so a test can change the world in between, e.g. someone else buys the last item.
  def checkout
    cart = Cart.create!(user: @user)
    cart.add_product(@product, 1)
    address = @user.addresses.create!(recipient_name: "Budi", phone: "08123456789", street: "Jl. Mawar 1",
                                      city: "Bandung", province: "Jawa Barat", postal_code: "40111")
    yield cart if block_given?
    Order.checkout(user: @user, cart: cart, address: address)
  end

  test "a successful checkout queues the order_created email" do
    order = checkout

    assert order.persisted?
    assert_equal [ "order_created" ], queued_order_emails
  end

  # checkout returns an UNSAVED order when stock runs out (the transaction is rolled back).
  # Notifying about an order that does not exist would send a broken email.
  # (We cannot put 99 items in the cart: CartItem already refuses more than the stock.
  #  So we sell out the product AFTER it is in the cart, which is how it happens for real.)
  test "a checkout that fails on stock queues nothing" do
    order = checkout { @product.update!(stock: 0) }

    assert_not order.persisted?
    assert_empty queued_order_emails
  end

  test "checkout records the current product price in the order" do
    order = checkout { @product.update!(price: 12_000) }

    assert_equal 12_000, order.reload.total
    assert_equal 12_000, order.order_items.sole.unit_price
  end

  test "checkout keeps the cart and rolls back stock changes if a later item is unavailable" do
    other_product = Product.create!(name: "Produk B", price: 5_000, stock: 1)

    assert_no_difference ["Order.count", "OrderItem.count"] do
      order = checkout do |cart|
        cart.add_product(other_product, 1)
        other_product.update!(stock: 0)
      end

      assert_not order.persisted?
      assert_includes order.errors[:base], "Stok produk Produk B tidak cukup"
    end

    assert_equal 3, @product.reload.stock
    assert_equal 0, other_product.reload.stock
    cart_contents = @user.cart.cart_items.pluck(:product_id, :quantity).to_h
    assert_equal({ @product.id => 1, other_product.id => 1 }, cart_contents)
  end

  # --- shipping -------------------------------------------------------------

  test "shipping a paid order queues the order_shipped email" do
    order = create_order(user: @user, product: @product, status: :paid)

    assert order.ship(courier: "JNE", tracking_number: "JNE123")
    assert_equal [ "order_shipped" ], queued_order_emails
  end

  # ship returns false when the courier/tracking number is missing: nothing was shipped.
  test "a failed ship (missing tracking number) queues nothing" do
    order = create_order(user: @user, product: @product, status: :paid)

    assert_not order.ship(courier: "JNE", tracking_number: "")
    assert_empty queued_order_emails
  end

  # ship returns false when the order is not paid yet.
  test "shipping an unpaid order queues nothing" do
    order = create_order(user: @user, product: @product, status: :pending)

    assert_not order.ship(courier: "JNE", tracking_number: "JNE123")
    assert_empty queued_order_emails
  end

  # --- delivered (pesanan sampai, Task 2) -------------------------------------
  # In-app + web push only, no email: an email would add nothing to the notification.

  def create_shipped(order_status: :shipped)
    create_order(user: @user, product: @product, status: order_status).tap do |order|
      order.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: 1.day.ago) if order_status == :shipped
    end
  end

  test "delivering notifies the customer without an email" do
    order = create_shipped

    assert_enqueued_with(job: NotificationJob, args: [ "order_delivered", order ]) do
      assert order.deliver
    end
    assert_empty queued_order_emails
  end

  test "a failed deliver sends nothing" do
    order = create_order(user: @user, product: @product, status: :paid)

    assert_no_enqueued_jobs only: NotificationJob do
      assert_not order.deliver
    end
    assert_empty queued_order_emails
  end

  test "delivering twice notifies only once" do
    order = create_shipped
    order.deliver
    clear_enqueued_jobs

    assert_no_enqueued_jobs only: NotificationJob do
      assert_not order.deliver
    end
  end

  # --- payments -------------------------------------------------------------

  test "admin confirm! queues the payment_confirmed email" do
    payment = create_submitted_payment(create_order(user: @user, product: @product, status: :pending))

    payment.confirm!

    assert_equal [ "payment_confirmed" ], queued_order_emails
  end

  # settle! is the gateway path (webhook says the money arrived). Same result for the customer,
  # so the same email.
  test "gateway settle! queues the payment_confirmed email" do
    order   = create_order(user: @user, product: @product, status: :pending)
    payment = order.payments.create!(channel: :gateway, status: :waiting, amount: order.total,
                                     external_id: "ch_#{SecureRandom.hex(4)}")

    payment.settle!

    assert_equal [ "payment_confirmed" ], queued_order_emails
  end

  test "admin reject! queues the payment_rejected email" do
    payment = create_submitted_payment(create_order(user: @user, product: @product, status: :pending))

    payment.reject!("Nominal tidak sesuai")

    assert_equal [ "payment_rejected" ], queued_order_emails
  end

  # --- automatic cancellation (Task 7) -----------------------------------------------
  # ExpireUnpaidOrdersJob calls cancel_if_expired. The customer must be told WHY the order disappeared.

  test "an expired unpaid order that gets auto-canceled notifies the customer" do
    order = create_order(user: @user, product: @product, status: :pending)
    order.update_columns(created_at: 3.days.ago)

    assert_enqueued_with(job: NotificationJob, args: [ "order_auto_canceled", order ]) do
      order.cancel_if_expired
    end

    assert order.reload.canceled?
    assert_equal [ "order_auto_canceled" ], queued_order_emails
  end

  # cancel_if_expired re-checks on the locked row: a proof uploaded at the last minute keeps the order.
  # Nothing was canceled, so nothing must be announced.
  test "an expired order with a transfer proof under review is not canceled and nobody is notified" do
    order = create_order(user: @user, product: @product, status: :pending)
    order.update_columns(created_at: 3.days.ago)
    create_submitted_payment(order)

    assert_no_enqueued_jobs only: NotificationJob do
      order.cancel_if_expired
    end

    assert order.reload.pending?
    assert_empty queued_order_emails
  end

  test "an order that is not expired yet is not canceled and nobody is notified" do
    order = create_order(user: @user, product: @product, status: :pending)

    assert_no_enqueued_jobs only: NotificationJob do
      order.cancel_if_expired
    end
    assert order.reload.pending?
  end

  # "auto-canceled" is only for the automatic path. An admin canceling by hand is a different event.
  test "a manual cancel does not send the auto-cancel notification" do
    order = create_order(user: @user, product: @product, status: :pending)

    assert_no_enqueued_jobs only: NotificationJob do
      order.cancel
    end
    assert_empty queued_order_emails
  end
end
