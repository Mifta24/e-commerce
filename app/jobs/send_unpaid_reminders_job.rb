class SendUnpaidRemindersJob < ApplicationJob
  queue_as :default

  # Runs every 15 minutes (config/schedule.yml). Order#send_payment_reminder sets reminded_at,
  # so an order is reminded only once even though it stays in the window for several runs.
  def perform
    Order.needs_payment_reminder.find_each do |order|
      order.send_payment_reminder
    rescue => e
      # one order failing does not stop the reminders for the others, but it is logged
      Rails.logger.error("Failed to send payment reminder for order #{order.id}: #{e.message}")
    end
  end
end
