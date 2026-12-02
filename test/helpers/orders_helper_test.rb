require "test_helper"

class OrdersHelperTest < ActionView::TestCase
  test "payment_status_badge tidak error untuk semua status" do
    Payment.statuses.each_key do |status|
      assert_nothing_raised { payment_status_badge(Payment.new(status: status)) }
    end
  end
end
