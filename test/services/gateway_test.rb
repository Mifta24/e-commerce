require "test_helper"

class GatewayTest < ActiveSupport::TestCase
  test "current mengembalikan adapter fake untuk provider fake" do
    assert_instance_of Gateway::Fake, Gateway.current
  end

  test "available? bernilai true di luar production" do
    assert Gateway.available?
  end
end
