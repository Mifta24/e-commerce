module Notifier
  # The kinds of emails that can be sent. If you add a new kind, also add a corresponding method to OrderMailer.
  EMAIL_KINDS = %i[order_created payment_confirmed payment_rejected order_shipped].freeze

  def self.call(kind, record)
    ActiveRecord.after_all_transactions_commit do
      if EMAIL_KINDS.include?(kind)
        OrderMailer.public_send(kind, record).deliver_later
      end
    rescue StandardError => e
      Rails.logger.error("[notifier] #{kind} for #{record.class}##{record.id} failed: #{e.class}: #{e.message}")
    end
    nil
  end
end
