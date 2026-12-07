require "test_helper"

class GatewayTest < ActiveSupport::TestCase
  test "current returns the fake adapter for the fake provider" do
    assert_instance_of Gateway::Fake, Gateway.current
  end

  test "available? is true outside production" do
    assert Gateway.available?
  end
end
