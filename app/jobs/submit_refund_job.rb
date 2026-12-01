class SubmitRefundJob < ApplicationJob
  queue_as :default
  retry_on Gateway::Error, SystemCallError, wait: :polynomially_longer, attempts: 5
  
  def perform(refund_id)
    refund = Refund.find(refund_id)
    return unless refund.requested? && refund.submitted_at.nil?

    refund.update!(external_id: "rf_#{SecureRandom.hex(8)}") if refund.external_id.blank?
      Gateway.current.refund(refund)
      refund.update!(submitted_at: Time.current)
  end
end
