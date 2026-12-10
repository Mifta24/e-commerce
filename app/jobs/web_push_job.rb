class WebPushJob < ApplicationJob
  queue_as :default
  include Rails.application.routes.url_helpers
  include NotificationsHelper

  def perform(notification)
    user = notification.user
    # Check if VAPID keys are configured. If not, there's no point in sending a push notification.
    return unless PushSubscription.vapid_configured?
    # Check if the user has any push subscriptions. If not, there's no point in sending a push notification.
    return unless user.push_enabled_for?(notification.kind)

    # Prepare the payload for the web push notification. The payload includes the title, body, icon, and data (which contains the path to the notification target). The notification_text and notification_target_path methods are assumed to be defined in the NotificationsHelper module.
    payload = {
      title: "E Commerce",
      options: {
        body: notification_text(notification),
        icon: "/icon.png",
        data: { path: notification_target_path(notification) }
      }
    }.to_json

    # Enqueue a WebPushDeliveryJob for each of the user's push subscriptions. This will send the prepared payload to each device that the user has subscribed to for push notifications.
    user.push_subscriptions.each { |subscription| WebPushDeliveryJob.perform_later(subscription, payload) }
  end
end