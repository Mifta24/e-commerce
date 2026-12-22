class Refund < ApplicationRecord
  belongs_to :order
  belongs_to :payment

  enum :status, { requested: 0, succeeded: 1, failed: 2 }
  validates :amount, numericality: { only_integer: true, greater_than: 0 }

  # The destination account of a manual refund, checked only when the customer submits it (submit_account).
  with_options on: :account do
    validates :account_bank, inclusion: { in: Payment::BANKS, message: "tidak valid" }
    validates :account_number, format: { with: /\A\d{6,20}\z/, message: "harus 6 sampai 20 angka" }
    validates :account_holder, presence: true, length: { maximum: 100 }
  end

  # A payment may only have one active refund. Calling this twice returns the same refund.
  # A new refund of a manual transfer asks the customer where the money should go.
  def self.request!(payment:, reason:)
    raise ArgumentError, "only confirmed payments can be refunded" unless payment.confirmed?

    existing = payment.refunds.where(status: %i[requested succeeded]).first
    return existing if existing

    refund = transaction do
      created = create!(order: payment.order, payment: payment, amount: payment.amount, reason: reason)
      created.audit!("refund.requested", "reason" => reason)
      created
    end
    Notifier.call(:refund_account_needed, refund) if payment.manual?
    refund
  end

  # A manual refund is transferred back by the admin, so the customer may set the account until it is paid out.
  # Gateway refunds go back through the gateway and never need an account.
  def account_editable? = requested? && payment.manual?

  # The admin cannot pay out yet: the customer has not said where the money goes.
  def awaiting_account? = account_editable? && account_number.blank?

  # The customer fills in (or changes) the destination account. Returns false with errors when refused.
  # Locked, so it cannot slip in while the admin marks the refund as paid out (Admin::RefundsController#complete).
  def submit_account(bank:, number:, holder:)
    saved = with_lock do
      replaced = account_number.present?
      unless account_editable?
        errors.add(:base, "Rekening tujuan refund ini tidak bisa diubah lagi.")
        next false
      end

      assign_attributes(account_bank: bank.to_s.strip,
                        account_number: number.to_s.gsub(/[\s.-]/, ""),
                        account_holder: holder.to_s.squish)
      # The account is validated only when the customer submits it, not when the refund is created.
      next false unless save(context: :account)
      audit!(replaced ? "refund.account_changed" : "refund.account_submitted")
      true
    end
    Notifier.call(:refund_account_submitted, self) if saved
    saved
  end

  # Writes one audit entry about this refund. Public because the admin controller and the gateway event
  # processor change a refund too. The bank account is deliberately NOT recorded: a log must not leak it.
  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "order_id" => order_id, "amount" => amount }.merge(extra))
  end
end
