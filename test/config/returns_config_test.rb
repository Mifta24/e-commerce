require "test_helper"

class ReturnsConfigTest < ActiveSupport::TestCase
  # Pesanan sampai, Task 1: the 7-day return window is gone; completion is now 3 days after delivery,
  # or 5 days after shipping when the order was never marked delivered.
  test "delivered completion defaults to 3 days and the shipped fallback to 5" do
    config = Rails.configuration.x.returns

    assert_equal 3, config.delivered_complete_days
    assert_equal 5, config.auto_complete_days
    assert_equal 7, config.ship_back_days
  end

  # The 7-day return window is gone (pesanan sampai, Task 4): a return depends on the order being delivered, not on a clock.
  test "there is no return window setting any more" do
    assert_nil Rails.configuration.x.returns.window_days
  end

  test "all values are Integers, not Strings from ENV" do
    config = Rails.configuration.x.returns

    assert_kind_of Integer, config.delivered_complete_days
    assert_kind_of Integer, config.ship_back_days
    assert_kind_of Integer, config.auto_complete_days
  end
end
