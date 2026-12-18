require "test_helper"
require "turbo/broadcastable/test_helper" # not loaded automatically (same as message_test.rb)

# Tests for the Notification model (Task 3, part A).
# The model is the "in-app inbox": one row = one message for ONE user about ONE record
# (an order, a payment, a return request, a refund). The record is a POLYMORPHIC association:
# notifiable_type stores the class name ("Order", "Payment", ...) and notifiable_id the id.
class NotificationTest < ActiveSupport::TestCase
  # Gives assert_turbo_stream_broadcasts / assert_no_turbo_stream_broadcasts (Task 4, realtime bell).
  include Turbo::Broadcastable::TestHelper
  # Gives assert_enqueued_with / assert_enqueued_jobs (Task 6, web push hook).
  include ActiveJob::TestHelper

  setup do
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin_a  = User.create!(name: "Admin A", email_address: "admin-a@example.com", password: "password", role: :admin)
    @admin_b  = User.create!(name: "Admin B", email_address: "admin-b@example.com", password: "password", role: :admin)
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order    = create_order(user: @customer, product: @product, status: :pending)
  end

  def build_notification(**attrs)
    Notification.new(user: @customer, kind: "order_created", notifiable: @order, **attrs)
  end

  # --- validation -----------------------------------------------------------

  test "a notification with a known kind is valid" do
    assert build_notification.valid?
  end

  # kind decides the text and the recipients. A typo such as "order_create" would make a
  # notification nobody can render, so the model only accepts kinds listed in Notification::KINDS.
  test "an unknown kind is invalid" do
    notification = build_notification(kind: "order_create")

    assert_not notification.valid?
    assert notification.errors.of_kind?(:kind, :inclusion)
  end

  # Every kind in the design table must be in KINDS, otherwise its notifications are rejected.
  test "KINDS lists every kind from the design" do
    expected = %w[order_created order_shipped order_delivered payment_confirmed payment_rejected payment_submitted
                  return_submitted return_approved return_rejected return_accepted
                  return_item_rejected return_not_received refund_succeeded
                  refund_account_needed refund_account_submitted
                  unpaid_reminder order_auto_canceled payment_amount_mismatch]

    assert_equal expected.sort, Notification::KINDS.map(&:to_s).sort
  end

  # --- read / unread --------------------------------------------------------

  # A new notification has read_at = nil, which means "not read yet".
  test "a new notification is unread" do
    notification = build_notification.tap(&:save!)

    assert_not notification.read?
    assert_includes Notification.unread, notification
  end

  test "mark_read! sets read_at and removes it from unread" do
    notification = build_notification.tap(&:save!)

    notification.mark_read!

    assert notification.read?
    assert_not_nil notification.reload.read_at
    assert_not_includes Notification.unread, notification
  end

  # Idempotent = calling it twice has the same effect as calling it once.
  # Clicking a notification twice must NOT move read_at to the second click's time.
  test "mark_read! is idempotent: a second call keeps the first read_at" do
    notification = build_notification.tap(&:save!)
    notification.mark_read!
    first_read_at = notification.reload.read_at

    travel 1.hour do
      notification.mark_read!
    end

    assert_equal first_read_at, notification.reload.read_at
  end

  # recent = newest first, so the bell list shows the latest event at the top.
  test "recent returns the newest notification first" do
    older = build_notification(created_at: 2.days.ago).tap(&:save!)
    newer = build_notification(kind: "order_shipped", created_at: 1.hour.ago).tap(&:save!)

    assert_equal [ newer, older ], Notification.recent.to_a
  end

  # --- the unique index (idempotency guard) ---------------------------------

  # A job can run twice (a retry, or Sidekiq re-delivering after a crash). The database itself must
  # refuse a second row for the same (user, kind, record), so we can never show a double notification.
  # We use insert! (which skips model validations) to prove the guard lives in the DATABASE, not only in Ruby.
  test "the database refuses a duplicate (user, kind, notifiable)" do
    build_notification.save!

    assert_raises(ActiveRecord::RecordNotUnique) do
      Notification.insert!({ user_id: @customer.id, kind: "order_created",
                             notifiable_type: "Order", notifiable_id: @order.id })
    end
  end

  # The same kind about the same order may still go to ANOTHER user (e.g. two admins).
  test "the same kind and record for a different user is allowed" do
    build_notification.save!

    assert Notification.create(user: @admin_a, kind: "order_created", notifiable: @order).persisted?
  end

  # --- recipients_for: WHO gets the notification -----------------------------

  # A customer submitted a transfer proof: every admin must review it.
  test "payment_submitted goes to every admin and not to the customer" do
    payment = @order.payments.create!(channel: :manual, status: :submitted, amount: @order.total,
                                      sender_name: "Budi", sender_bank: "BCA",
                                      proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })

    recipients = Notification.recipients_for(:payment_submitted, payment)

    assert_equal [ @admin_a, @admin_b ].sort_by(&:id), recipients.sort_by(&:id)
    assert_not_includes recipients, @customer
  end

  # A payment result is private: only the owner of the order hears about it, never the admins.
  test "payment_confirmed goes only to the order owner" do
    payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: @order.total,
                                      external_id: "ch_test", paid_at: Time.current)

    assert_equal [ @customer ], Notification.recipients_for(:payment_confirmed, payment)
  end

  test "order_created goes only to the order owner" do
    assert_equal [ @customer ], Notification.recipients_for(:order_created, @order)
  end

  test "order_delivered goes only to the order owner" do
    assert_equal [ @customer ], Notification.recipients_for(:order_delivered, @order)
    assert_equal [ @customer ], Notification.recipients_for("order_delivered", @order)
  end

  # Task 7: both are about the customer's own order.
  test "unpaid_reminder and order_auto_canceled go only to the order owner" do
    assert_equal [ @customer ], Notification.recipients_for(:unpaid_reminder, @order)
    assert_equal [ @customer ], Notification.recipients_for(:order_auto_canceled, @order)
  end

  # Return requests: the customer's new request goes to admins; the admin's decision goes back to the customer.
  test "return_submitted goes to admins, return_approved goes to the customer" do
    order = create_completed_order(user: @customer, product: @product)
    return_request = create_return_request(order)

    assert_equal [ @admin_a, @admin_b ].sort_by(&:id),
                 Notification.recipients_for(:return_submitted, return_request).sort_by(&:id)
    assert_equal [ @customer ], Notification.recipients_for(:return_approved, return_request)
  end

  test "refund_succeeded goes to the owner of the refunded order" do
    order = create_completed_order(user: @customer, product: @product)
    refund = create_refund(order)

    assert_equal [ @customer ], Notification.recipients_for(:refund_succeeded, refund)
  end

  # Manual refunds: the customer is asked for an account; the admins hear when it is filled in.
  test "refund_account_needed goes to the customer, refund_account_submitted goes to admins" do
    order = create_completed_order(user: @customer, product: @product)
    refund = create_refund(order)

    assert_equal [ @customer ], Notification.recipients_for(:refund_account_needed, refund)
    assert_equal [ @admin_a, @admin_b ].sort_by(&:id),
                 Notification.recipients_for(:refund_account_submitted, refund).sort_by(&:id)
  end

  # recipients_for accepts the kind as a Symbol or a String: the job receives a String
  # (job arguments are serialized to JSON, which has no symbols).
  test "recipients_for accepts the kind as a string" do
    assert_equal [ @customer ], Notification.recipients_for("order_created", @order)
  end

  # --- association on User ----------------------------------------------------

  # Deleting a user deletes their notifications (has_many ..., dependent: :destroy),
  # so no row is left pointing to a user that no longer exists.
  test "user.notifications lists the user's notifications and is destroyed with the user" do
    notification = build_notification(user: @admin_a).tap(&:save!)

    assert_includes @admin_a.notifications, notification
    @admin_a.destroy!
    assert_not Notification.exists?(notification.id)
  end

  # --- realtime bell (Task 4) -------------------------------------------------
  # When a notification is created, the server pushes a new bell (with the new unread count)
  # over ActionCable to the stream [user, :notifications]. Only that user's open pages listen there.

  test "creating a notification broadcasts a new bell to that user's stream" do
    # capture_... returns the broadcasts so we can look inside (assert_... only counts them).
    broadcasts = capture_turbo_stream_broadcasts([ @customer, :notifications ]) do
      build_notification.save!
    end

    # The broadcast is a <turbo-stream action="replace" target="notification_bell"> with the new count inside.
    stream = broadcasts.sole # exactly one broadcast
    assert_equal "replace", stream["action"]
    assert_equal "notification_bell", stream["target"]
    assert_match %r{class="[^"]*badge[^"]*"[^>]*>\s*1\s*<}, stream.to_html # the badge now says 1
  end

  # Other users' pages must not receive anything (and must not learn that something happened).
  test "creating a notification broadcasts nothing to another user's stream" do
    assert_no_turbo_stream_broadcasts([ @admin_a, :notifications ]) do
      build_notification.save!
    end
  end

  # Same rule as the email: the realtime push is a side effect. If ActionCable/Redis is down,
  # the notification row must still be saved (the user sees it on the next page load).
  test "a failing broadcast does not prevent saving the notification" do
    original = Turbo::StreamsChannel.method(:broadcast_replace_to)
    Turbo::StreamsChannel.define_singleton_method(:broadcast_replace_to) { |*, **| raise StandardError, "cable is down" }

    assert_difference "Notification.count", 1 do
      assert_nothing_raised { build_notification.save! }
    end
  ensure
    Turbo::StreamsChannel.define_singleton_method(:broadcast_replace_to, original)
  end

  # --- web push (Task 6) --------------------------------------------------------
  # Same hook point as the bell: after the row is COMMITTED, so WebPushJob can always load it.

  test "creating a pushable notification enqueues WebPushJob" do
    notification = nil

    assert_enqueued_with(job: WebPushJob) do
      notification = build_notification(kind: "order_shipped").tap(&:save!)
    end

    assert_enqueued_with(job: WebPushJob, args: [ notification ])
  end

  test "creating a non-pushable notification enqueues no WebPushJob" do
    assert_no_enqueued_jobs(only: WebPushJob) do
      build_notification(kind: "order_created").save! # the customer just placed it: bell only
    end
  end

  # NotificationJob uses create_or_find_by!, and Sidekiq may run it twice. The second run FINDS the
  # row instead of creating it, so after_create_commit does not fire again: still one push.
  test "running NotificationJob twice enqueues WebPushJob only once" do
    assert_enqueued_jobs 1, only: WebPushJob do
      NotificationJob.perform_now("order_shipped", @order)
      NotificationJob.perform_now("order_shipped", @order)
    end
  end

  # Review Focus 1. Redis down while a notification is created: the row (and the bell) must survive.
  test "the notification is still saved when enqueueing the push fails" do
    original = WebPushJob.method(:perform_later)
    WebPushJob.define_singleton_method(:perform_later) { |*| raise StandardError, "redis is down" }

    assert_difference "Notification.count", 1 do
      assert_nothing_raised { build_notification(kind: "order_shipped").save! }
    end
  ensure
    WebPushJob.define_singleton_method(:perform_later, original)
  end
end
