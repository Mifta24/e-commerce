require "test_helper"

# Gateway.safe_pay_url?: the only URLs we send a customer to (or print in a link) after a gateway answered.
# Allowed: a path on our own site, or an https URL whose host is in config.x.gateway.pay_hosts.
class GatewayPayUrlTest < ActiveSupport::TestCase
  setup do
    @original = Rails.configuration.x.gateway.pay_hosts
    Rails.configuration.x.gateway.pay_hosts = [ "pay.example-gateway.test" ]
  end

  teardown { Rails.configuration.x.gateway.pay_hosts = @original }

  test "a path on our own site is safe" do
    assert Gateway.safe_pay_url?("/fake_gateway/charges/ch_abc123")
  end

  test "an https URL on an allowed host is safe, with a path and a query" do
    assert Gateway.safe_pay_url?("https://pay.example-gateway.test/snap/v4/redirection/abc?lang=id")
    assert Gateway.safe_pay_url?("https://PAY.example-gateway.test/x"), "host names are not case sensitive"
  end

  test "a host that is not on the list is refused" do
    assert_not Gateway.safe_pay_url?("https://evil.example/pay")
    assert_not Gateway.safe_pay_url?("https://pay.example-gateway.test.evil.example/pay") # starts like ours, ends like theirs
    assert_not Gateway.safe_pay_url?("https://evil-pay.example-gateway.test/pay")         # a sibling sub-domain
  end

  test "the userinfo trick is refused: the part before @ is not the host" do
    assert_not Gateway.safe_pay_url?("https://pay.example-gateway.test@evil.example/pay")
    assert_not Gateway.safe_pay_url?("https://user:secret@pay.example-gateway.test/pay")
  end

  test "plain http is refused even on an allowed host" do
    assert_not Gateway.safe_pay_url?("http://pay.example-gateway.test/pay")
  end

  test "schemes that run code or carry data are refused" do
    [ "javascript:alert(1)", "JaVaScRiPt:alert(1)", "data:text/html,<script>alert(1)</script>", "vbscript:x" ].each do |url|
      assert_not Gateway.safe_pay_url?(url), "#{url} must be refused"
    end
  end

  test "a path that is secretly another site is refused" do
    [ "//evil.example/pay", "/\\evil.example/pay", "/\t/evil.example/pay", "/ok\n//evil.example" ].each do |url|
      assert_not Gateway.safe_pay_url?(url), "#{url.inspect} must be refused"
    end
  end

  test "empty, nil and malformed values are refused" do
    [ nil, "", "   ", "not a url", "https://", "https://[bad", "pay.example-gateway.test/pay" ].each do |url|
      assert_not Gateway.safe_pay_url?(url), "#{url.inspect} must be refused"
    end
  end

  test "with no hosts configured, only our own paths are safe" do
    Rails.configuration.x.gateway.pay_hosts = []

    assert Gateway.safe_pay_url?("/fake_gateway/charges/ch_abc123")
    assert_not Gateway.safe_pay_url?("https://pay.example-gateway.test/pay")
  end
end
