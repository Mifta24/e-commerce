# Satu tagihan di gateway tiruan.
class FakeGateway::Charge < ApplicationRecord
  enum :status, { unpaid: 0, paid: 1, failed: 2, expired: 3, canceled: 4 }

  before_validation :isi_external_id, on: :create

  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # unpaid -> paid. Mengembalikan false bila status lain (sudah dibayar, gagal, dst).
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

  def isi_external_id
    self.external_id ||= "ch_#{SecureRandom.hex(8)}"
  end
end
