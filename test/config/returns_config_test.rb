require "test_helper"

class ReturnsConfigTest < ActiveSupport::TestCase
  test "return window, ship-back deadline, and auto-completion default to 7 days" do
    config = Rails.configuration.x.returns

    assert_equal 7, config.window_days
    assert_equal 7, config.ship_back_days
    assert_equal 7, config.auto_complete_days
  end

  test "all values are Integers, not Strings from ENV" do
    config = Rails.configuration.x.returns

    assert_kind_of Integer, config.window_days
    assert_kind_of Integer, config.ship_back_days
    assert_kind_of Integer, config.auto_complete_days
  end
end
