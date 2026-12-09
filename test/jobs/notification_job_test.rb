require "test_helper"

# NotificationJob turns ONE event ("payment 42 was confirmed") into one Notification row per recipient.
#
#   NotificationJob.perform_later("payment_confirmed", payment)
#
# The kind arrives as a String: job arguments are stored as JSON in Redis, and JSON has no symbols.
# The record arrives as a GlobalID ("gid://e-commerce/Payment/42") and is loaded again when the job runs.
#
# Here we call perform_now, which runs the job immediately in the test process (no queue, no Redis),
# so we can look at the database right after.
class NotificationJobTest < ActiveJob::TestCase
  setup do
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order    = create_order(user: @customer, product: @product, status: :pending)
    @payment  = @order.payments.create!(channel: :manual, status: :submitted, amount: @order.total,
                                        sender_name: "Budi", sender_bank: "BCA",
                                        proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })
  end

  def create_admin(name)
    User.create!(name: name, email_address: "#{name.parameterize}@example.com", password: "password", role: :admin)
  end

  test "creates a notification for the order owner" do
    NotificationJob.perform_now("payment_confirmed", @payment)

    notification = Notification.sole # sole = "exactly one row, give it to me" (raises if 0 or 2+)
    assert_equal @customer, notification.user
    assert_equal "payment_confirmed", notification.kind
    assert_equal @payment, notification.notifiable
    assert_not notification.read?
  end

  # Review Focus 2. Sidekiq guarantees "at least once", not "exactly once": after a crash or a retry
  # the same job can run again. Running it twice must still leave ONE notification.
  test "running the same job twice creates only one notification" do
    NotificationJob.perform_now("payment_confirmed", @payment)

    assert_no_difference "Notification.count" do
      NotificationJob.perform_now("payment_confirmed", @payment)
    end
  end

  # The second run must also not crash: a crash would make Sidekiq retry it again and again.
  test "running the job again when the notification already exists does not raise" do
    Notification.create!(user: @customer, kind: "payment_confirmed", notifiable: @payment)

    assert_nothing_raised { NotificationJob.perform_now("payment_confirmed", @payment) }
    assert_equal 1, Notification.count
  end

  # One event, many recipients: every admin gets their own row (and their own read/unread state).
  test "payment_submitted creates one notification per admin and none for the customer" do
    admins = [ create_admin("Admin A"), create_admin("Admin B"), create_admin("Admin C") ]

    assert_difference "Notification.count", 3 do
      NotificationJob.perform_now("payment_submitted", @payment)
    end

    assert_equal admins.map(&:id).sort, Notification.pluck(:user_id).sort
    assert_not Notification.exists?(user: @customer)
  end

  # Idempotency per recipient: if the job dies halfway (2 of 3 admins done) and Sidekiq retries it,
  # the retry fills in the missing admin without duplicating the other two.
  test "a retry after a partial run only adds the missing notifications" do
    admin_a, admin_b, admin_c = create_admin("Admin A"), create_admin("Admin B"), create_admin("Admin C")
    [ admin_a, admin_b ].each { |admin| Notification.create!(user: admin, kind: "payment_submitted", notifiable: @payment) }

    assert_difference "Notification.count", 1 do
      NotificationJob.perform_now("payment_submitted", @payment)
    end
    assert Notification.exists?(user: admin_c, kind: "payment_submitted")
  end

  # Review Focus 4 (Task 5). The job stores only a GlobalID ("gid://.../Payment/42"). If the payment is
  # deleted before the worker gets to it, loading it fails with ActiveJob::DeserializationError.
  # Retrying is pointless (the record will not come back), so the job must be DISCARDED:
  # no exception (no retry loop in Sidekiq) and no notification.
  test "a job whose record was deleted in the meantime is discarded" do
    NotificationJob.perform_later("payment_confirmed", @payment)
    @payment.destroy!

    assert_nothing_raised { perform_enqueued_jobs }
    assert_equal 0, Notification.count
  end

  # The recipients are looked up when the job RUNS, not when the event happened.
  # With no admin in the system there is simply nobody to notify: that is not an error.
  test "no recipients means no notifications and no error" do
    assert_no_difference "Notification.count" do
      NotificationJob.perform_now("payment_submitted", @payment)
    end
  end
end
