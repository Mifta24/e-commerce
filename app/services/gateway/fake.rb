# Adapter untuk gateway tiruan (FakeGateway).
class Gateway::Fake
  def create_charge(payment, return_url:)
    charge = FakeGateway::Charge.create!(amount: payment.amount, return_url: return_url)

    Gateway::Charge.new(
      external_id: charge.external_id,
      pay_url: Rails.application.routes.url_helpers.fake_gateway_charge_path(charge.external_id)
    )
  end

  # Membatalkan tagihan yang belum dibayar. Yang sudah dibayar atau tidak dikenal dibiarkan.
def cancel_charge(payment)
  FakeGateway::Charge.find_by(external_id: payment.external_id)&.cancel!
  nil
end

# Mengembalikan refund ke pelanggan. Hanya bisa untuk tagihan yang sudah dibayar. Yang belum dibayar atau tidak dikenal dibiarkan.
def refund(refund)
  charge = FakeGateway::Charge.find_by(external_id: refund.payment.external_id)
  raise Gateway::Error, "tagihan tidak ditemukan atau belum dibayar" unless charge&.paid?

  FakeGateway::DeliverWebhookJob.perform_later(charge.id, "refund.succeeded", refund.external_id)
  nil
end

  # Urutan penting: tanda tangan diperiksa DULU. Isi body tidak disentuh sebelum terbukti asli.
  def parse_webhook(raw_body, headers)
    FakeGateway::Signature.verify!(
      raw_body, headers["X-Gateway-Signature"], secret: Rails.configuration.x.gateway.webhook_secret
    )

    data = JSON.parse(raw_body)
    raise Gateway::InvalidPayload, "body bukan objek JSON" unless data.is_a?(Hash)

    isi = data["data"]
    unless data["id"].present? && data["type"].present? && isi.is_a?(Hash) && isi["charge_id"].present?
      raise Gateway::InvalidPayload, "id, type, atau data.charge_id hilang"
    end

    Gateway::Event.new(
      event_id: data["id"],
      type: data["type"],
      payment_external_id: isi["charge_id"],
      refund_external_id: isi["refund_id"],
      occurred_at: Time.iso8601(data["created_at"].to_s)
    )
  rescue JSON::ParserError, ArgumentError => e
    raise Gateway::InvalidPayload, e.message
  end
end
