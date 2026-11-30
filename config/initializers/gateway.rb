# Konfigurasi gateway pembayaran. Provider "fake" = gateway tiruan di dalam aplikasi ini.
Rails.application.config.x.gateway.provider       = ENV.fetch("GATEWAY_PROVIDER", "fake").to_sym
Rails.application.config.x.gateway.webhook_url    = ENV.fetch("GATEWAY_WEBHOOK_URL", "http://localhost:3000/webhooks/payments")
# Di production secret wajib diisi lewat ENV; kalau kosong, semua callback ditolak (gagal tertutup).
Rails.application.config.x.gateway.webhook_secret =
  Rails.env.production? ? ENV["GATEWAY_WEBHOOK_SECRET"] : ENV.fetch("GATEWAY_WEBHOOK_SECRET", "dev-only-secret")
