require "test_helper"

# WebPushDeliveryJob sends ONE push to ONE device:
#
#   WebPushDeliveryJob.perform_later(push_subscription, payload_json)
#
# It is the `WebPush.payload_send(...)` you ran by hand in Task 3, moved into a job, plus what to do
# when the push service says no:
#   410 Gone / 404 Not Found  -> the device unsubscribed or the subscription is dead: delete the row, never retry
#   5xx / 429 / timeouts      -> temporary: try again later (Active Job retry_on)
#
# One job per device (not one job for all of a user's devices): if the laptop times out and the job
# is retried, the phone that already got the push does not get it a second time.
class WebPushDeliveryJobTest < ActiveJob::TestCase
  PAYLOAD = { title: "E Commerce", options: { body: "Halo", data: { path: "/orders/1" } } }.to_json.freeze

  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @subscription = @user.push_subscriptions.create!(
      endpoint: "https://push.example/device-1", p256dh: "p256dh-key", auth: "auth-secret"
    )
    @original_vapid = Rails.configuration.x.vapid.dup
    Rails.configuration.x.vapid = ActiveSupport::OrderedOptions.new.merge!(
      public_key: "test-public-key", private_key: "test-private-key", subject: "mailto:admin@localhost"
    )
  end

  teardown do
    Rails.configuration.x.vapid = @original_vapid
  end

  # --- happy path -------------------------------------------------------------

  test "sends the payload to the subscription's endpoint with the VAPID keys" do
    calls = capture_web_push { WebPushDeliveryJob.perform_now(@subscription, PAYLOAD) }

    call = calls.sole
    assert_equal PAYLOAD, call[:message]
    assert_equal "https://push.example/device-1", call[:endpoint]
    assert_equal "p256dh-key", call[:p256dh]
    assert_equal "auth-secret", call[:auth]
    assert_equal({ subject: "mailto:admin@localhost", public_key: "test-public-key", private_key: "test-private-key" },
                 call[:vapid])
  end

  # --- dead devices: delete, do not retry ---------------------------------------

  # 410: the user unsubscribed in the browser, cleared site data, or the subscription expired.
  test "deletes the subscription when it has expired (410)" do
    assert_difference "PushSubscription.count", -1 do
      capture_web_push(raise_with: push_error(WebPush::ExpiredSubscription)) do
        WebPushDeliveryJob.perform_now(@subscription, PAYLOAD)
      end
    end

    assert_no_enqueued_jobs only: WebPushDeliveryJob # retrying a dead device is pointless
  end

  # 404: the push service does not know this endpoint (anymore).
  test "deletes the subscription when it is invalid (404)" do
    assert_difference "PushSubscription.count", -1 do
      capture_web_push(raise_with: push_error(WebPush::InvalidSubscription)) do
        WebPushDeliveryJob.perform_now(@subscription, PAYLOAD)
      end
    end

    assert_no_enqueued_jobs only: WebPushDeliveryJob
  end

  # --- temporary problems: keep the device, try again later -------------------
  # With retry_on, perform_now does not raise: Active Job puts the job back in the queue instead.

  test "retries later when the push service has a server error (5xx)" do
    capture_web_push(raise_with: push_error(WebPush::PushServiceError)) do
      assert_enqueued_with(job: WebPushDeliveryJob, args: [ @subscription, PAYLOAD ]) do
        WebPushDeliveryJob.perform_now(@subscription, PAYLOAD)
      end
    end

    assert PushSubscription.exists?(@subscription.id), "a temporary error must not delete the device"
  end

  test "retries later when the push service says slow down (429)" do
    capture_web_push(raise_with: push_error(WebPush::TooManyRequests)) do
      assert_enqueued_with(job: WebPushDeliveryJob) do
        WebPushDeliveryJob.perform_now(@subscription, PAYLOAD)
      end
    end

    assert PushSubscription.exists?(@subscription.id)
  end

  test "retries later on a network timeout" do
    capture_web_push(raise_with: Net::OpenTimeout.new) do
      assert_enqueued_with(job: WebPushDeliveryJob) do
        WebPushDeliveryJob.perform_now(@subscription, PAYLOAD)
      end
    end

    assert PushSubscription.exists?(@subscription.id)
  end

  # The device was deleted (user clicked "Matikan") after the job was queued but before it ran.
  # Loading the subscription then fails; ApplicationJob's discard_on DeserializationError drops the job quietly.
  test "does nothing when the subscription was deleted before the job ran" do
    WebPushDeliveryJob.perform_later(@subscription, PAYLOAD)
    @subscription.destroy!

    calls = capture_web_push do
      assert_nothing_raised { perform_enqueued_jobs }
    end

    assert_empty calls
  end
end
