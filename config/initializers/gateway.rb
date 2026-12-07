# Payment gateway configuration. Provider "fake" = the fake gateway inside this application.
Rails.application.config.x.gateway.provider       = ENV.fetch("GATEWAY_PROVIDER", "fake").to_sym
Rails.application.config.x.gateway.webhook_url    = ENV.fetch("GATEWAY_WEBHOOK_URL", "http://localhost:3000/webhooks/payments")
# In production the secret must be set via ENV; if blank, all callbacks are rejected (fail closed).
Rails.application.config.x.gateway.webhook_secret =
  Rails.env.production? ? ENV["GATEWAY_WEBHOOK_SECRET"] : ENV.fetch("GATEWAY_WEBHOOK_SECRET", "dev-only-secret")
