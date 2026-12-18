class Notification < ApplicationRecord
  # Constants
  # Every kind that may be stored. Strings, because the kind column is a string.
  KINDS = %w[
    order_created order_shipped order_delivered
    payment_submitted payment_confirmed payment_rejected
    return_submitted return_approved return_rejected return_accepted return_item_rejected return_not_received
    refund_succeeded refund_account_needed refund_account_submitted unpaid_reminder order_auto_canceled payment_amount_mismatch
  ].freeze

  # Associations
  belongs_to :user
  belongs_to :notifiable, polymorphic: true

  validates :kind, inclusion: { in: KINDS }

  scope :unread, -> { where(read_at: nil) }
  scope :read,   -> { where.not(read_at: nil) }
  scope :recent, -> { order(created_at: :desc) }

  # after COMMIT: broadcast only once the row is really saved (same idea as Notifier).
  after_create_commit :broadcast_bell
  after_create_commit :enqueue_web_push

  # Returns the list of users who should receive a notification of the given kind for the given record.
  def self.recipients_for(kind, record)
    case kind.to_s
    when "payment_submitted", "return_submitted", "refund_account_submitted", "payment_amount_mismatch"
      User.admin.to_a                  # something an admin must act on
    when "order_created", "order_delivered", "order_shipped", "unpaid_reminder", "order_auto_canceled",
         "return_approved", "return_rejected", "return_accepted", "return_item_rejected", "return_not_received"
      [ record.user ]                  # Order and ReturnRequest both have a user
    when "payment_confirmed", "payment_rejected", "refund_succeeded", "refund_account_needed"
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

  private

  # Realtime: push the new bell (new unread count) to this user's open pages.
  # A side effect: if ActionCable/Redis is down, the notification is still saved
  # (the user sees it on the next page load).
  def broadcast_bell
    broadcast_replace_to user, :notifications, target: "notification_bell",
                         partial: "notifications/bell", locals: { user: user }
  rescue StandardError => e
    Rails.logger.error("[notification] broadcast failed for notification #{id}: #{e.class}: #{e.message}")
  end

  def enqueue_web_push
    # Only kinds that can be pushed at all; WebPushJob decides the rest (keys, preferences, devices).
    return unless NotificationPreference::KINDS.include?(kind)

  # Enqueue the job to send a web push notification for this notification. If there is an error while enqueuing the job, it logs the error message.
  WebPushJob.perform_later(self)
  rescue StandardError => e
    Rails.logger.error("[notification] enqueue web push failed for notification #{id}: #{e.class}: #{e.message}")
  end
end
