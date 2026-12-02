class WebhookEvent < ApplicationRecord
enum :outcome, { applied: 0, ignored: 1 }

# mengklaim event: yang pertama menang. Mengembalikan record atau nil sudah pernah diterima. Gunakan transaction agar tidak ada race condition.
def self.claim(provider:, event:, payload:)
  hasil = insert({
    provider: provider, event_id: event.event_id, event_type: event.type,
    payment_external_id: event.payment_external_id, payload: payload
  }, unique_by: %i[provider event_id], returning: %i[id]
  )
  id = hasil.rows.dig(0, 0)
  find(id) if id
end

def finish!(outcome)
  update!(outcome: outcome, processed_at: Time.current)
end
end
