class Refund < ApplicationRecord
  belongs_to :order
  belongs_to :payment

  enum :status, { requested: 0, succeeded: 1, failed: 2 }
  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # Satu pembayaran hanya boleh punya satu refund aktif. Dipanggil dua kali = refund yang sama.
  def self.request!(payment:, reason:)
    raise ArgumentError, "hanya pembayaran confirmed yang bisa direfund" unless payment.confirmed?

    payment.refunds.where(status: %i[requested succeeded]).first ||
      create!(order: payment.order, payment: payment, amount: payment.amount, reason: reason)
  end
end