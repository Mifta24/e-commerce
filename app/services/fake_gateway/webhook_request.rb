# Membangun body + header callback bertanda tangan untuk satu event.
module FakeGateway::WebhookRequest
  Request = Data.define(:body, :headers)

  def self.build(charge:, type:, now: Time.current, refund_external_id: nil)
    body = {
      # id deterministik: kiriman ulang event yang sama membawa id yang sama (kunci idempotensi).
      # Untuk event refund, id memakai id refund karena satu tagihan bisa punya beberapa event.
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
