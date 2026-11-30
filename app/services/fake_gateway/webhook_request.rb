# Membangun body + header callback bertanda tangan untuk satu event.
module FakeGateway::WebhookRequest
  Request = Data.define(:body, :headers)

  def self.build(charge:, type:, now: Time.current)
    body = {
      # id deterministik: pengiriman ulang event yang sama membawa id yang sama (kunci idempotensi)
      id: "evt_#{charge.external_id}_#{type}",
      type: type,
      created_at: now.iso8601,
      data: { charge_id: charge.external_id, amount: charge.amount }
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
