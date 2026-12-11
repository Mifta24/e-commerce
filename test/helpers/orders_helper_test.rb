require "test_helper"

class OrdersHelperTest < ActionView::TestCase
  test "payment_status_badge does not raise for any status" do
    Payment.statuses.each_key do |status|
      assert_nothing_raised { payment_status_badge(Payment.new(status: status)) }
    end
  end

  test "every order status has a label and a badge" do
    Order.statuses.each_key do |status|
      assert_nothing_raised { order_status_label(status) }
      assert_nothing_raised { order_status_badge(Order.new(status: status)) }
    end
  end

  test "delivered has the label Sudah Sampai and a badge" do
    assert_equal "Sudah Sampai", order_status_label("delivered")
    assert_includes order_status_badge(Order.new(status: :delivered)), "Sudah Sampai"
  end

  test "delivered has a different badge color from shipped" do
    assert_not_equal ORDER_STATUS["shipped"][:color], ORDER_STATUS["delivered"][:color]
  end
end
