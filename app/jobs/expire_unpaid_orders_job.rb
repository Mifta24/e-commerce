class ExpireUnpaidOrdersJob < ApplicationJob
  queue_as :default

  def perform
    Order.expired_unpaid.find_each do |order|
      order.cancel_if_expired
     rescue => e
      # one order failing to cancel does not stop the job, but it is logged
      Rails.logger.error("Failed to cancel order #{order.id}: #{e.message}")
    end
  end
end
