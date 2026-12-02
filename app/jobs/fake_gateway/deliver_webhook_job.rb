# Mengirim callback dari gateway tiruan ke toko. Seperti gateway asli: bila penerima
# gagal atau tidak bisa dihubungi, coba lagi dengan jeda yang makin lama.
class FakeGateway::DeliverWebhookJob < ApplicationJob
  queue_as :default

  retry_on FakeGateway::DeliveryError, SystemCallError, SocketError, Net::OpenTimeout, Net::ReadTimeout,
           wait: :polynomially_longer, attempts: 5

 def perform(charge_id, type, refund_external_id = nil)
    charge  = FakeGateway::Charge.find(charge_id)
    request = FakeGateway::WebhookRequest.build(charge: charge, type: type, refund_external_id: refund_external_id)

    response = FakeGateway.transport.call(Rails.configuration.x.gateway.webhook_url, request.body, request.headers)
    raise FakeGateway::DeliveryError, "penerima membalas #{response.code}" unless response.is_a?(Net::HTTPSuccess)
 end
end
