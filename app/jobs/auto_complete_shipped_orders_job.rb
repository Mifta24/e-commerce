class AutoCompleteShippedOrdersJob < ApplicationJob
  queue_as :default

  def perform
    Order.auto_completable.find_each do |order|
      order.complete
    rescue => e
      Rails.logger.error("Gagal menyelesaikan pesanan #{order.id}: #{e.message}")
    end
  end
end