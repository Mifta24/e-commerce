# Adapter for the fake gateway (FakeGateway).
class Gateway::Fake
  def create_charge(payment, return_url:)
    charge = FakeGateway::Charge.create!(amount: payment.amount, return_url: return_url)

    Gateway::Charge.new(
      external_id: charge.external_id,
      pay_url: Rails.application.routes.url_helpers.fake_gateway_charge_path(charge.external_id)
    )
  end

  # Cancels a charge that has not been paid. Paid or unknown charges are left alone.
  def cancel_charge(payment)
    FakeGateway::Charge.find_by(external_id: payment.external_id)&.cancel!
    nil
  end

  # Returns a refund to the customer. Only possible for charges that have been paid; unpaid or unknown charges raise.
  # The answer (refund.succeeded / refund.failed) follows the charge's test switch, set on the gateway page.
  def refund(refund)
    charge = FakeGateway::Charge.find_by(external_id: refund.payment.external_id)
    raise Gateway::Error, "charge not found or not paid" unless charge&.paid?

    type = charge.fail_refunds? ? "refund.failed" : "refund.succeeded"
    FakeGateway::DeliverWebhookJob.perform_later(charge.id, type, refund.external_id)
    nil
  end

  # Order matters: the signature is checked FIRST. The body is not touched until it is proven genuine.
  def parse_webhook(raw_body, headers)
    FakeGateway::Signature.verify!(
      raw_body, headers["X-Gateway-Signature"], secret: Rails.configuration.x.gateway.webhook_secret
    )

    data = JSON.parse(raw_body)
    raise Gateway::InvalidPayload, "body is not a JSON object" unless data.is_a?(Hash)

    payload = data["data"]
    unless data["id"].present? && data["type"].present? && payload.is_a?(Hash) && payload["charge_id"].present?
      raise Gateway::InvalidPayload, "id, type, or data.charge_id is missing"
    end

    Gateway::Event.new(
      event_id: data["id"],
      type: data["type"],
      payment_external_id: payload["charge_id"],
      refund_external_id: payload["refund_id"],
      amount: payload["amount"].is_a?(Integer) ? payload["amount"] : nil,
      occurred_at: Time.iso8601(data["created_at"].to_s)
    )
  rescue JSON::ParserError, ArgumentError => e
    raise Gateway::InvalidPayload, e.message
  end
end
