# HMAC signature for callbacks. Header format: "t=<unix_ts>,v1=<hex>"
# where v1 = HMAC-SHA256(secret, "#{t}.#{body}").
module FakeGateway::Signature
  TOLERANCE = 300 # seconds; callbacks older/further ahead than this are rejected (prevents replay)

  def self.sign(body, secret:, timestamp: Time.current.to_i)
    raise ArgumentError, "secret must not be blank" if secret.blank?

    "t=#{timestamp},v1=#{compute(body, secret, timestamp)}"
  end

  # Pass -> true. Fail -> Gateway::InvalidSignature.
  def self.verify!(body, header, secret:, now: Time.current)
    raise Gateway::InvalidSignature, "secret is blank" if secret.blank?

    # parts without "=" are ignored, so an arbitrary header ends in InvalidSignature, not some other error
    parts     = header.to_s.split(",").filter_map { |s| key, value = s.split("=", 2); [ key, value ] if value }.to_h
    timestamp = parts["t"]
    signature = parts["v1"]

    raise Gateway::InvalidSignature, "malformed header" unless timestamp&.match?(/\A\d+\z/) && signature.present?
    raise Gateway::InvalidSignature, "timestamp out of tolerance" if (now.to_i - timestamp.to_i).abs > TOLERANCE

    # constant-time comparison: does not leak how many characters already match
    expected = compute(body, secret, timestamp)
    raise Gateway::InvalidSignature, "wrong signature" unless ActiveSupport::SecurityUtils.secure_compare(expected, signature)

    true
  end

  def self.compute(body, secret, timestamp)
    OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
  end
  private_class_method :compute
end
