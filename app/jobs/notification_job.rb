class NotificationJob < ApplicationJob
  queue_as :default

  def perform(kind, record)
    recipients = Notification.recipients_for(kind, record)
    recipients.each do |user|
      Notification.create_or_find_by!(user: user, kind: kind, notifiable: record)
    end
  end
end
