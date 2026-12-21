# Payment gateway configuration. Provider "fake" = the fake gateway inside this application.
Rails.application.config.x.gateway.provider       = ENV.fetch("GATEWAY_PROVIDER", "fake").to_sym
# Hosts the customer may be sent to for paying (comma separated), e.g. "app.midtrans.com". Empty = none, so only
# paths on our own site are accepted (the fake gateway). A real gateway MUST be listed here, or its pay urls are refused.
Rails.application.config.x.gateway.pay_hosts = ENV.fetch("GATEWAY_PAY_HOSTS", "").split(",").map { |host| host.strip.downcase }.reject(&:blank?)
Rails.application.config.x.gateway.webhook_url    = ENV.fetch("GATEWAY_WEBHOOK_URL", "http://localhost:3000/webhooks/payments")
# In production the secret must be set via ENV; if blank, all callbacks are rejected (fail closed).
Rails.application.config.x.gateway.webhook_secret =
  Rails.env.production? ? ENV["GATEWAY_WEBHOOK_SECRET"] : ENV.fetch("GATEWAY_WEBHOOK_SECRET", "dev-only-secret")
