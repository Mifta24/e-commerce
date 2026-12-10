class WebPushDeliveryJob < ApplicationJob
  queue_as :default

  # Temporary push service / network problems: keep the device and try again later.
  retry_on WebPush::PushServiceError, WebPush::TooManyRequests, Net::OpenTimeout, Net::ReadTimeout, SystemCallError, wait: :polynomially_longer, attempts: 5

  #  Sends one push to one device
  def perform(push_subscription, payload_json)
    vapid = Rails.configuration.x.vapid
    # The WebPush.payload_send method is called with the necessary parameters to send the notification. If the subscription is expired or invalid, it rescues the exceptions and destroys the push_subscription record to clean up the database.
    WebPush.payload_send(
    message:  payload_json,
    endpoint: push_subscription.endpoint,
    p256dh:   push_subscription.p256dh,
    auth:     push_subscription.auth,
    vapid:    { subject: vapid[:subject], public_key: vapid[:public_key], private_key: vapid[:private_key] }
  )

  rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription
    #  If the subscription is expired or invalid, it rescues the exceptions and destroys the push_subscription record to clean up the database.
    push_subscription.destroy
  end
end
