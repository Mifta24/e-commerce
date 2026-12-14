class AutoCompleteShippedOrdersJob < ApplicationJob
  queue_as :default

  # This job is scheduled to run every hour. It finds all orders that have been shipped or delivered and are eligible for auto-completion, and marks them as completed.
  def perform
    Order.auto_completable.find_each do |order|
      order.complete
    rescue => e
      Rails.logger.error("Failed to complete order #{order.id}: #{e.message}")
    end
  end
end