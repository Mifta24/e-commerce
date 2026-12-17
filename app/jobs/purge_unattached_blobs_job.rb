class PurgeUnattachedBlobsJob < ApplicationJob
  queue_as :default

  def perform
    cutoff = 2.days.ago

    ActiveStorage::Blob.unattached
      .where(created_at: ...cutoff)
      .find_each(batch_size: 100, &:purge)
  end
end