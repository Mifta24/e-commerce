# A single charge at the fake gateway.
class FakeGateway::Charge < ApplicationRecord
  enum :status, { unpaid: 0, paid: 1, failed: 2, expired: 3, canceled: 4 }

  before_validation :assign_external_id, on: :create

  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # Every outcome is only possible from "unpaid". Each returns true if it happened,
  # false for any other status (already paid, failed, expired, canceled).
  def pay!    = finish_as(:paid)
  def fail!   = finish_as(:failed)
  def expire! = finish_as(:expired)
  def cancel! = finish_as(:canceled)

  private

  def finish_as(status)
    return false unless unpaid?

    update!(status: status)
    true
  end

  def assign_external_id
    self.external_id ||= "ch_#{SecureRandom.hex(8)}"
  end
end
