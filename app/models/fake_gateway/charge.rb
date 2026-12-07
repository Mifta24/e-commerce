# A single charge at the fake gateway.
class FakeGateway::Charge < ApplicationRecord
  enum :status, { unpaid: 0, paid: 1, failed: 2, expired: 3, canceled: 4 }

  before_validation :assign_external_id, on: :create

  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # unpaid -> paid. Returns false for any other status (already paid, failed, etc.).
  def pay!
    return false unless unpaid?

    update!(status: :paid)
    true
  end

  def cancel!
  return false unless unpaid?

  update!(status: :canceled)
  true
  end

  private

  def assign_external_id
    self.external_id ||= "ch_#{SecureRandom.hex(8)}"
  end
end
