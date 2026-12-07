class Webhooks::PaymentsController < ActionController::API
  def create
    event = Gateway.current.parse_webhook(request.raw_post, request.headers)

    # claim + apply in ONE transaction: if applying fails, the claim is rolled back too
    result = WebhookEvent.transaction do
      claim = WebhookEvent.claim(provider: Rails.configuration.x.gateway.provider.to_s,
                                 event: event, payload: request.raw_post)

      if claim.nil?
        :duplicate # this event was already received
      else
        outcome = PaymentEventProcessor.call(event)
        claim.finish!(outcome)
        outcome
      end
    end

    Rails.logger.info("[webhook] #{event.type} #{event.event_id} => #{result}")
    head :ok
  rescue Gateway::InvalidSignature
    head :unauthorized
  rescue Gateway::InvalidPayload
    head :bad_request
  end
end