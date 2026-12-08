class Notification < ApplicationRecord
  # Constants
  # Every kind that may be stored. Strings, because the kind column is a string.
  KINDS = %w[
    order_created order_shipped
    payment_submitted payment_confirmed payment_rejected
    return_submitted return_approved return_rejected return_accepted return_item_rejected return_not_received
    refund_succeeded
  ].freeze

  # Associations
  belongs_to :user
  belongs_to :notifiable, polymorphic: true

  validates :kind, inclusion: { in: KINDS }

  scope :unread, -> { where(read_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  # Returns the list of users who should receive a notification of the given kind for the given record.
  def self.recipients_for(kind, record)
    case kind.to_s
    when "payment_submitted", "return_submitted"
      User.admin.to_a                  # something an admin must act on
    when "order_created", "order_shipped",
         "return_approved", "return_rejected", "return_accepted", "return_item_rejected", "return_not_received"
      [ record.user ]                  # Order and ReturnRequest both have a user
    when "payment_confirmed", "payment_rejected", "refund_succeeded"
      [ record.order.user ]            # Payment and Refund reach the customer through their order
    else
      raise ArgumentError, "unknown notification kind: #{kind}"
    end
  end

  def read?
    read_at.present?
  end

  # Mark the notification as read by setting the read_at timestamp to the current time.
  def mark_read!
    update!(read_at: Time.current) unless read?
      self
  end
end
