require "test_helper"

# WebPushJob is the "fan-out" step between a Notification and the devices:
#
#   Notification created (after commit)
#     -> WebPushJob.perform_later(notification)
#          checks: VAPID configured? kind pushable? user did not turn it off?
#          builds the payload ONCE
#          -> WebPushDeliveryJob.perform_later(subscription, payload)   one per device (Task 4)
#
# Fallback: when WebPushJob decides not to push, nothing else changes. The bell (NotificationJob)
# and the email (Notifier) were already handled on their own path.
class WebPushJobTest < ActiveJob::TestCase
  include Rails.application.routes.url_helpers

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :shipped)

    @phone  = subscribe(@user, "https://push.example/phone")
    @laptop = subscribe(@user, "https://push.example/laptop")
    subscribe(@other, "https://push.example/sari")

    @original_vapid = Rails.configuration.x.vapid.dup
    Rails.configuration.x.vapid = ActiveSupport::OrderedOptions.new.merge!(
      public_key: "test-public-key", private_key: "test-private-key", subject: "mailto:admin@localhost"
    )
  end

  teardown do
    Rails.configuration.x.vapid = @original_vapid
  end

  def subscribe(user, endpoint)
    user.push_subscriptions.create!(endpoint: endpoint, p256dh: "k", auth: "a")
  end

  def notify(kind, record = @order)
    Notification.create!(user: @user, kind: kind, notifiable: record)
  end

  def enqueued_deliveries
    enqueued_jobs.select { |job| job["job_class"] == "WebPushDeliveryJob" }
  end

  # --- fan-out ----------------------------------------------------------------

  test "enqueues one delivery per device of the notification's user" do
    notification = notify("order_shipped")

    WebPushJob.perform_now(notification)

    assert_equal 2, enqueued_deliveries.size # phone + laptop; Sari's device is not touched
  end

  test "the payload carries the notification text and the order path" do
    notification = notify("order_shipped")

    WebPushJob.perform_now(notification)

    payload = JSON.parse(enqueued_deliveries.first["arguments"].last)
    assert_equal "E Commerce", payload["title"]
    assert_equal "Pesanan #{@order.invoice_number} sudah dikirim.", payload.dig("options", "body")
    assert_equal "/icon.png", payload.dig("options", "icon")
    assert_equal order_path(@order), payload.dig("options", "data", "path")
  end

  test "a user without devices gets no delivery, and no error" do
    @user.push_subscriptions.destroy_all

    assert_nothing_raised { WebPushJob.perform_now(notify("order_shipped")) }
    assert_empty enqueued_deliveries
  end

  # --- when NOT to push (the bell and email still happen elsewhere) ----------

  test "does nothing for a kind that is not pushable" do
    WebPushJob.perform_now(notify("order_created"))

    assert_empty enqueued_deliveries
  end

  test "does nothing when the user turned the kind off" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: false)

    WebPushJob.perform_now(notify("order_shipped"))

    assert_empty enqueued_deliveries
  end

  # Review Focus 5. No keys: stop quietly instead of failing (and being retried) for every notification.
  test "does nothing when VAPID keys are missing" do
    Rails.configuration.x.vapid.private_key = ""

    assert_nothing_raised { WebPushJob.perform_now(notify("order_shipped")) }
    assert_empty enqueued_deliveries
  end

  # --- end to end through both jobs ---------------------------------------------

  # Review Focus 2. The laptop's subscription is dead (410); the phone must still get the push,
  # and the dead row must be cleaned up.
  test "a dead device does not stop the others" do
    notification = notify("order_shipped")
    dead = @laptop.endpoint

    calls = capture_web_push(raise_with: ->(endpoint) { push_error(WebPush::ExpiredSubscription) if endpoint == dead }) do
      WebPushJob.perform_now(notification)
      perform_enqueued_jobs(only: WebPushDeliveryJob)
    end

    assert_equal [ @phone.endpoint, dead ].sort, calls.map { |call| call[:endpoint] }.sort
    assert PushSubscription.exists?(@phone.id)
    assert_not PushSubscription.exists?(@laptop.id)
  end
end
