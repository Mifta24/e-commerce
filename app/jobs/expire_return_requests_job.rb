class ExpireReturnRequestsJob < ApplicationJob
  queue_as :default

  def perform
    ReturnRequest.expirable.find_each do |retur|
      retur.expire
    rescue => e
      Rails.logger.error("Gagal mengubah permintaan retur menjadi kedaluwarsa #{retur.id}: #{e.message}")
    end
  end
end