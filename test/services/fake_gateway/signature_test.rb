require "test_helper"

class FakeGateway::SignatureTest < ActiveSupport::TestCase
  SECRET = "test-secret"
  BODY   = '{"id":"evt_1","type":"payment.paid"}'
  NOW    = Time.utc(2026, 11, 30, 12, 0, 0)

  def signature(body = BODY, secret: SECRET, time: NOW)
    FakeGateway::Signature.sign(body, secret: secret, timestamp: time.to_i)
  end

  def assert_rejected(header, body: BODY, secret: SECRET)
    assert_raises(Gateway::InvalidSignature) do
      FakeGateway::Signature.verify!(body, header, secret: secret, now: NOW)
    end
  end

  test "sign produces the format t=<time>,v1=<hex sha256>" do
    assert_match(/\At=#{NOW.to_i},v1=[0-9a-f]{64}\z/, signature)
  end

  test "sign is deterministic for the same input, and a different body gives a different result" do
    assert_equal signature, signature
    assert_not_equal signature, signature(BODY + " ")
  end

  test "verify! accepts a correct signature" do
    assert FakeGateway::Signature.verify!(BODY, signature, secret: SECRET, now: NOW)
  end

  test "verify! rejects a body changed by one character" do
    assert_rejected signature, body: BODY.sub("paid", "paod")
  end

  test "verify! rejects a different secret" do
    assert_rejected signature, secret: "other-secret"
  end

  test "verify! rejects a missing or malformed header" do
    [ nil, "", "t=#{NOW.to_i}", "v1=abc", "t=abc,v1=abc", "garbage" ].each do |header|
      assert_rejected header
    end
  end

  test "verify! rejects a timestamp more than 5 minutes behind or ahead" do
    assert_rejected signature(time: NOW - 301.seconds)
    assert_rejected signature(time: NOW + 301.seconds)
  end

  test "verify! accepts a timestamp just within the 5-minute limit" do
    assert FakeGateway::Signature.verify!(BODY, signature(time: NOW - 299.seconds), secret: SECRET, now: NOW)
  end

  test "an empty secret is rejected, not treated as valid" do
    [ nil, "" ].each do |secret|
      assert_raises(ArgumentError) { FakeGateway::Signature.sign(BODY, secret: secret, timestamp: NOW.to_i) }
      assert_rejected signature, secret: secret
    end
  end
end
