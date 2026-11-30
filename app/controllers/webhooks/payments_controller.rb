# Penerima callback dari gateway. Bukan browser: tanpa login, tanpa CSRF, tanpa cek browser.
# Satu-satunya pengaman adalah tanda tangan HMAC, yang diperiksa SEBELUM isi body disentuh.
class Webhooks::PaymentsController < ActionController::API
  def create
    # raw_post = byte persis seperti dikirim. Tanda tangan dihitung dari sini, bukan dari params.
    event = Gateway.current.parse_webhook(request.raw_post, request.headers)
    hasil = PaymentEventProcessor.call(event)

    Rails.logger.info("[webhook] #{event.type} #{event.event_id} => #{hasil}")
    head :ok
  rescue Gateway::InvalidSignature
    head :unauthorized
  rescue Gateway::InvalidPayload
    head :bad_request
  end
end
