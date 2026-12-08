require "test_helper"

# Notifier is the single entry point used by Order/Payment transitions:
#   Notifier.call(:payment_confirmed, payment)
# It decides what to enqueue:
#   - NotificationJob (the in-app notification) for EVERY kind
#   - an OrderMailer email only for the kinds in Notifier::EMAIL_KINDS
#
# ActiveJob::TestCase swaps the real queue for an in-memory recorder, so no Redis is needed here.
# We can then ask "which jobs were enqueued?" with assert_enqueued_jobs.
class NotifierTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  # Why this matters: the worker may be fast. If the job is queued while the database transaction
  # that created the order is still open, the worker can run Order.find(id) before the data is saved
  # and crash with RecordNotFound. So Notifier must wait for the commit.
  test "enqueues only after the surrounding transaction has committed" do
    Order.transaction do
      Notifier.call(:order_created, @order)

      assert_no_enqueued_jobs # still inside the transaction: nothing queued yet
    end

    # the transaction is closed now, so the email job is queued
    assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob
  end

  test "enqueues immediately when there is no open transaction" do
    assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob do
      Notifier.call(:order_created, @order)
    end
  end

  # Review Focus 1. Redis can be down, the mail queue can be broken, etc.
  # The email is a side effect: its failure must never break the payment/order step that triggered it.
  test "never raises, even when enqueueing fails" do
    # Replace OrderMailer.order_created with a version that explodes, just for this test.
    # (define_singleton_method changes only this one object; ensure puts the original back.)
    original = OrderMailer.method(:order_created)
    OrderMailer.define_singleton_method(:order_created) { |*| raise StandardError, "redis is down" }

    assert_nothing_raised { Notifier.call(:order_created, @order) }
  ensure
    OrderMailer.define_singleton_method(:order_created, original)
  end

  # Kinds without an email (e.g. admin-only notifications in Task 3) must not try to build a mailer.
  test "does not send an email for a kind that has no mailer" do
    assert_no_enqueued_jobs only: ActionMailer::MailDeliveryJob do
      Notifier.call(:payment_submitted, @order)
    end
  end

  # --- in-app notification (Task 3) -------------------------------------------

  # The kind is passed as a STRING: job arguments are serialized to JSON, which has no symbols.
  # (Passing a Symbol works too, but it is stored with a special marker; a plain string is simpler to read
  #  in the Sidekiq Web UI.) The record is passed as-is: Active Job turns it into a GlobalID.
  test "enqueues NotificationJob with the kind as a string and the record" do
    assert_enqueued_with(job: NotificationJob, args: [ "order_created", @order ]) do
      Notifier.call(:order_created, @order)
    end
  end

  # An email kind gets both: the email AND the in-app notification.
  test "an email kind enqueues both the email and the notification" do
    Notifier.call(:order_created, @order)

    assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob
    assert_enqueued_jobs 1, only: NotificationJob
  end

  # A kind without an email still gets the in-app notification.
  test "a kind without an email still enqueues the notification" do
    assert_enqueued_with(job: NotificationJob, args: [ "payment_submitted", @order ]) do
      Notifier.call(:payment_submitted, @order)
    end
  end

  # The notification job also waits for the commit, for the same reason as the email.
  test "the notification is also enqueued only after commit" do
    Order.transaction do
      Notifier.call(:order_created, @order)

      assert_no_enqueued_jobs only: NotificationJob
    end

    assert_enqueued_jobs 1, only: NotificationJob
  end

  # The two side effects are independent: a broken mailer must not swallow the in-app notification.
  # (If both lived inside ONE rescue, the exception from the mailer would skip the notification line.)
  test "a failing email does not prevent the in-app notification" do
    original = OrderMailer.method(:order_created)
    OrderMailer.define_singleton_method(:order_created) { |*| raise StandardError, "smtp is down" }

    assert_enqueued_with(job: NotificationJob, args: [ "order_created", @order ]) do
      Notifier.call(:order_created, @order)
    end
  ensure
    OrderMailer.define_singleton_method(:order_created, original)
  end
end
