class NotificationsController < ApplicationController
  # Every action starts from current_user.notifications: someone else's notification is "not found" (404).
  def index
    @notifications = current_user.notifications.recent.includes(:notifiable).page(params[:page]).per(20)
  end

  # Clicking a notification marks it read and opens the order it is about.
  def read
    notification = current_user.notifications.find(params[:id])
    notification.mark_read!
    redirect_to helpers.notification_target_path(notification)
  end

  # Only the unread ones, so notifications read earlier keep their original read time.
  def read_all
    current_user.notifications.unread.update_all(read_at: Time.current)
    redirect_to notifications_path
  end
end
