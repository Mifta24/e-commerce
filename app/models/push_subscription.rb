class PushSubscription < ApplicationRecord
  belongs_to :user
  validates :endpoint, presence: true, uniqueness: true
  validates :p256dh, presence: true
  validates :auth, presence: true

  def self.vapid_configured?
  [Rails.configuration.x.vapid.public_key, Rails.configuration.x.vapid.private_key, Rails.configuration.x.vapid.subject].all?(&:present?)
  end

end
