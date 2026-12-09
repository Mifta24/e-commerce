require "test_helper"

# Task 7: "please pay soon" reminder for unpaid orders.
#
# Timeline of an unpaid order (defaults: deadline 24 h, reminder 2 h before the deadline):
#
#   created ─────────────── 22 h ──────── 24 h ──────────►
#            too early      │  REMINDER   │  expired: ExpireUnpaidOrdersJob cancels it
#                           │   WINDOW    │
#
# Order.needs_payment_reminder finds the orders inside the window that were not reminded yet.
# Order#send_payment_reminder sends it ONCE: it stores reminded_at, so a second run skips the order.
class OrderPaymentReminderTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 50)
  end

  # A pending order created `age` ago.
  def unpaid_order(age:)
    create_order(user: @user, product: @product, status: :pending).tap do |order|
      order.update_columns(created_at: age.ago)
    end
  end

  def queued_order_emails
    enqueued_jobs
      .select { |job| job[:job] == ActionMailer::MailDeliveryJob && job[:args][0] == "OrderMailer" }
      .map { |job| job[:args][1] }
  end

  # --- the scope: who needs a reminder? --------------------------------------------

  test "an order inside the window needs a reminder" do
    order = unpaid_order(age: 23.hours)

    assert_includes Order.needs_payment_reminder, order
  end

  test "an order that is still fresh does not need a reminder yet" do
    order = unpaid_order(age: 1.hour)

    assert_not_includes Order.needs_payment_reminder, order
  end

  # Past the deadline the order is about to be canceled; a "please pay" message would be wrong.
  test "an order past the deadline does not get a reminder" do
    order = unpaid_order(age: 25.hours)

    assert_not_includes Order.needs_payment_reminder, order
  end

  # Review Focus 5: never remind someone who already paid or whose order is over.
  test "paid and canceled orders do not get a reminder" do
    paid     = unpaid_order(age: 23.hours).tap { |order| order.update_columns(status: Order.statuses[:paid]) }
    canceled = unpaid_order(age: 23.hours).tap { |order| order.update_columns(status: Order.statuses[:canceled]) }

    assert_not_includes Order.needs_payment_reminder, paid
    assert_not_includes Order.needs_payment_reminder, canceled
  end

  # The customer already uploaded a transfer proof; the admin just has not checked it yet.
  # Same rule as Order.expired_unpaid (such orders are not canceled either).
  test "an order whose transfer proof is waiting for the admin does not get a reminder" do
    order = unpaid_order(age: 23.hours)
    order.payments.create!(channel: :manual, status: :submitted, amount: order.total,
                           sender_name: "Budi", sender_bank: "BCA",
                           proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })

    assert_not_includes Order.needs_payment_reminder, order
  end

  test "an order that was already reminded is not reminded again" do
    order = unpaid_order(age: 23.hours)
    order.update_columns(reminded_at: 30.minutes.ago)

    assert_not_includes Order.needs_payment_reminder, order
  end

  # The window is "deadline - reminder_hours_before" up to "deadline". If someone configures a reminder
  # as early as (or earlier than) the deadline itself, the window makes no sense: send no reminders.
  test "a reminder setting not smaller than the deadline disables reminders" do
    order = unpaid_order(age: 23.hours)
    original = Rails.configuration.x.payment.reminder_hours_before
    Rails.configuration.x.payment.reminder_hours_before = Rails.configuration.x.payment.deadline_hours

    assert_empty Order.needs_payment_reminder
    assert_not order.send_payment_reminder
  ensure
    Rails.configuration.x.payment.reminder_hours_before = original
  end

  test "the reminder time is configurable and defaults to 2 hours" do
    assert_equal 2, Rails.configuration.x.payment.reminder_hours_before
  end

  # --- sending it --------------------------------------------------------------------

  test "send_payment_reminder marks the order and queues the email and the notification" do
    order = unpaid_order(age: 23.hours)

    assert_enqueued_with(job: NotificationJob, args: [ "unpaid_reminder", order ]) do
      assert order.send_payment_reminder
    end

    assert_not_nil order.reload.reminded_at
    assert_equal [ "unpaid_reminder" ], queued_order_emails
  end

  # Review Focus 5: running it twice (the job runs every 15 minutes) must not send a second reminder.
  test "send_payment_reminder sends only once" do
    order = unpaid_order(age: 23.hours)
    order.send_payment_reminder

    assert_no_enqueued_jobs do
      assert_not order.send_payment_reminder
    end
  end

  # The job picks a list of orders first and reminds them one by one. In between, the customer may
  # pay. send_payment_reminder re-checks the conditions on the locked row, so it then does nothing.
  test "send_payment_reminder does nothing when the order no longer qualifies" do
    order = unpaid_order(age: 23.hours)
    Order.find(order.id).update_columns(status: Order.statuses[:paid]) # paid "meanwhile", by another process

    assert_no_enqueued_jobs do
      assert_not order.send_payment_reminder
    end
    assert_nil order.reload.reminded_at
  end
end
