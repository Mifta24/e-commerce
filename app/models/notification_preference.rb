class NotificationPreference < ApplicationRecord
  belongs_to :user

  KINDS = %w[
    order_shipped
    order_delivered
    payment_confirmed
    payment_rejected
    unpaid_reminder
    refund_account_needed
  ].freeze

  LABELS = {
    "order_shipped" => "Pesanan dikirim",
    "order_delivered" => "Pesanan sampai",
    "payment_confirmed" => "Pembayaran dikonfirmasi",
    "payment_rejected" => "Pembayaran ditolak",
    "unpaid_reminder" => "Pengingat pembayaran",
    "refund_account_needed" => "Permintaan rekening refund"
  }.freeze

  validates :kind, presence: true, uniqueness: { scope: :user_id }, inclusion: { in: KINDS }
end
