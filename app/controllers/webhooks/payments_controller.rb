class Webhooks::PaymentsController < ActionController::API
  def create
    event = Gateway.current.parse_webhook(request.raw_post, request.headers)

    # klaim + terapkan dalam SATU transaksi: kalau penerapan gagal, klaim ikut dibatalkan
    hasil = WebhookEvent.transaction do
      klaim = WebhookEvent.claim(provider: Rails.configuration.x.gateway.provider.to_s,
                                 event: event, payload: request.raw_post)

      if klaim.nil?
        :duplicate # event ini sudah pernah diterima
      else
        outcome = PaymentEventProcessor.call(event)
        klaim.finish!(outcome)
        outcome
      end
    end

    Rails.logger.info("[webhook] #{event.type} #{event.event_id} => #{hasil}")
    head :ok
  rescue Gateway::InvalidSignature
    head :unauthorized
  rescue Gateway::InvalidPayload
    head :bad_request
  end
end