class Webhooks::PaymentsController < ActionController::API
  # Flood guard per IP. Generous on purpose: a genuine gateway sends bursts when it retries.
  # Machines call this, not browsers, so the answer is a bare 429, not a redirect.
  rate_limit to: 60, within: 1.minute, only: :create, with: -> { head :too_many_requests }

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