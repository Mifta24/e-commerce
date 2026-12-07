# Builds the body + signed callback headers for a single event.
module FakeGateway::WebhookRequest
  Request = Data.define(:body, :headers)

  def self.build(charge:, type:, now: Time.current, refund_external_id: nil)
    body = {
      # deterministic id: re-sending the same event carries the same id (idempotency key).
      # For refund events, the id uses the refund id because one charge can have several events.
      id: "evt_#{refund_external_id || charge.external_id}_#{type}",
      type: type,
      created_at: now.iso8601,
      data: { charge_id: charge.external_id, amount: charge.amount, refund_id: refund_external_id }.compact
    }.to_json

    signature = FakeGateway::Signature.sign(
      body, secret: Rails.configuration.x.gateway.webhook_secret, timestamp: now.to_i
    )

    Request.new(
      body: body,
      headers: { "Content-Type" => "application/json", "X-Gateway-Signature" => signature }
    )
  end
end
