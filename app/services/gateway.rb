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

  # The fake gateway must not be used in production: customers would get stuck on a page that does not exist.
  def self.available?
    !(Rails.configuration.x.gateway.provider == :fake && Rails.env.production?)
  end
end
