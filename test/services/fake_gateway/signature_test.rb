require "test_helper"

class FakeGateway::SignatureTest < ActiveSupport::TestCase
  SECRET = "rahasia"
  BODY   = '{"id":"evt_1","type":"payment.paid"}'
  NOW    = Time.utc(2026, 11, 30, 12, 0, 0)

  def tanda_tangan(body = BODY, secret: SECRET, waktu: NOW)
    FakeGateway::Signature.sign(body, secret: secret, timestamp: waktu.to_i)
  end

  def tolak(header, body: BODY, secret: SECRET)
    assert_raises(Gateway::InvalidSignature) do
      FakeGateway::Signature.verify!(body, header, secret: secret, now: NOW)
    end
  end

  test "sign menghasilkan format t=<waktu>,v1=<hex sha256>" do
    assert_match(/\At=#{NOW.to_i},v1=[0-9a-f]{64}\z/, tanda_tangan)
  end

  test "sign untuk input yang sama selalu sama, body berbeda hasilnya berbeda" do
    assert_equal tanda_tangan, tanda_tangan
    assert_not_equal tanda_tangan, tanda_tangan(BODY + " ")
  end

  test "verify! menerima tanda tangan yang benar" do
    assert FakeGateway::Signature.verify!(BODY, tanda_tangan, secret: SECRET, now: NOW)
  end

  test "verify! menolak body yang diubah satu karakter" do
    tolak tanda_tangan, body: BODY.sub("paid", "paod")
  end

  test "verify! menolak secret yang berbeda" do
    tolak tanda_tangan, secret: "rahasia-lain"
  end

  test "verify! menolak header yang hilang atau rusak" do
    [ nil, "", "t=#{NOW.to_i}", "v1=abc", "t=abc,v1=abc", "sembarang" ].each do |header|
      tolak header
    end
  end

  test "verify! menolak timestamp lebih dari 5 menit di belakang atau di depan" do
    tolak tanda_tangan(waktu: NOW - 301.seconds)
    tolak tanda_tangan(waktu: NOW + 301.seconds)
  end

  test "verify! menerima timestamp tepat di dalam batas 5 menit" do
    assert FakeGateway::Signature.verify!(BODY, tanda_tangan(waktu: NOW - 299.seconds), secret: SECRET, now: NOW)
  end

  test "secret kosong ditolak, bukan dianggap valid" do
    [ nil, "" ].each do |secret|
      assert_raises(ArgumentError) { FakeGateway::Signature.sign(BODY, secret: secret, timestamp: NOW.to_i) }
      tolak tanda_tangan, secret: secret
    end
  end
end
