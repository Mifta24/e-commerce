class ExpireReturnRequestsJob < ApplicationJob
  queue_as :default

  def perform
    ReturnRequest.expirable.find_each do |return_request|
      return_request.expire
    rescue => e
      Rails.logger.error("Failed to expire return request #{return_request.id}: #{e.message}")
    end
  end
end