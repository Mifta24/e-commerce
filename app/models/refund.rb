class Refund < ApplicationRecord
  belongs_to :order
  belongs_to :payment

  enum :status, { requested: 0, succeeded: 1, failed: 2 }
  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # A payment may only have one active refund. Calling this twice returns the same refund.
  def self.request!(payment:, reason:)
    raise ArgumentError, "only confirmed payments can be refunded" unless payment.confirmed?

    payment.refunds.where(status: %i[requested succeeded]).first ||
      create!(order: payment.order, payment: payment, amount: payment.amount, reason: reason)
  end
end