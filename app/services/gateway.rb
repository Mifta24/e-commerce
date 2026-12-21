# Adapter layer for the payment provider. The rest of the app only talks through Gateway.current and
# these two structures, without knowing the provider's real format. Switching to a real gateway = writing a new adapter.
#
# The contract of an adapter:
#   create_charge(payment, return_url:) -> Gateway::Charge   # creates a charge at the provider
#   parse_webhook(raw_body, headers)    -> Gateway::Event    # verifies the signature + normalizes;
#                                                            # raises Gateway::InvalidSignature / InvalidPayload
module Gateway
  def self.current
    case Rails.configuration.x.gateway.provider
    when :fake then Gateway::Fake.new
    else raise Gateway::Error, "provider gateway tidak dikenal: #{Rails.configuration.x.gateway.provider}"
    end
  end

  # May we send a customer to this url (redirect) or print it as a link? The url comes from the gateway's answer,
  # so it is not trusted. Safe means: a path on our own site, or an https url whose host is in config.x.gateway.pay_hosts.
  # Everything else is refused: other hosts, plain http, "javascript:", "//evil.com", "user@host" tricks, control characters.
  def self.safe_pay_url?(url)
    value = url.to_s
    return false if value.blank? || value.match?(/[[:space:][:cntrl:]]/)

    # our own path. "//evil.com" and "/\evil.com" look like paths, but a browser reads them as another site
    return !value.start_with?("//") && !value.include?("\\") if value.start_with?("/")

    uri = URI.parse(value)
    uri.scheme == "https" && uri.userinfo.nil? && uri.host.present? &&
      Rails.configuration.x.gateway.pay_hosts.include?(uri.host.downcase)
  rescue URI::InvalidURIError
    false
  end

  # The fake gateway must not be used in production: customers would get stuck on a page that does not exist.
  def self.available?
    !(Rails.configuration.x.gateway.provider == :fake && Rails.env.production?)
  end
end
