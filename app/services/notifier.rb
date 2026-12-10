module Notifier
  # The kinds of emails that can be sent. If you add a new kind, also add a corresponding method to OrderMailer.
  EMAIL_KINDS = %i[order_created payment_confirmed payment_rejected order_shipped unpaid_reminder order_auto_canceled].freeze
  # Emails to the admins (AdminMailer), for things an admin has to act on.
  ADMIN_EMAIL_KINDS = %i[payment_submitted].freeze

  def self.call(kind, record)
    ActiveRecord.after_all_transactions_commit do
      safely(kind, record) { NotificationJob.perform_later(kind.to_s, record) }
      safely(kind, record) { OrderMailer.public_send(kind, record).deliver_later } if EMAIL_KINDS.include?(kind)
      safely(kind, record) { AdminMailer.public_send(kind, record).deliver_later } if ADMIN_EMAIL_KINDS.include?(kind)
    end
    nil
  end

  # Runs the block; a failure to enqueue is logged instead of breaking the transition that called Notifier.
  def self.safely(kind, record)
    yield
  rescue StandardError => e
    Rails.logger.error("[notifier] #{kind} for #{record.class}##{record.id} failed: #{e.class}: #{e.message}")
  end
end
