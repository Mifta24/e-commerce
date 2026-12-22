class AuditLog < ApplicationRecord
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :auditable, polymorphic: true

  ACTIONS = %w[
    payment.confirmed payment.rejected payment.settled payment.received_late payment.flagged
    order.shipped order.delivered order.completed order.canceled
    refund.requested refund.completed refund.succeeded refund.failed
    refund.account_submitted refund.account_changed
    return.approved return.rejected return.accepted return.item_rejected return.not_received
    product.created product.updated product.deleted
    comment.hidden comment.restored comment.reports_dismissed
    rating.hidden rating.restored
    user.muted user.unmuted
    admin.signed_in user.password_changed user.password_reset
    category.created category.updated category.deleted
  ].freeze
  validates :action, presence: true, inclusion: { in: ACTIONS }

  # Records an audit log entry with the given action, auditable object, and optional details.
  # The actor is automatically set to the current user (Current.user).
  def self.record!(action, auditable, details = {}, actor: Current.user)
    create!(action: action, auditable: auditable, details: details,
            actor: actor, ip_address: Current.ip_address)
  end

  # Override readonly? to make audit logs immutable after creation.
  def readonly?
    persisted?
  end
end
