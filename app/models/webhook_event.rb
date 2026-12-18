class WebhookEvent < ApplicationRecord
enum :outcome, { applied: 0, ignored: 1, flagged: 2 } # flagged: looked genuine but needs a human (e.g. wrong amount)

# Claims an event: the first one wins. Returns the record, or nil if it was already received. Uses a unique index to avoid race conditions.
def self.claim(provider:, event:, payload:)
  result = insert({
    provider: provider, event_id: event.event_id, event_type: event.type,
    payment_external_id: event.payment_external_id, payload: payload
  }, unique_by: %i[provider event_id], returning: %i[id]
  )
  id = result.rows.dig(0, 0)
  find(id) if id
end

def finish!(outcome)
  update!(outcome: outcome, processed_at: Time.current)
end
end
