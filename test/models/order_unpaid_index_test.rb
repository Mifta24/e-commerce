require "test_helper"

# The two cron sweeps (ExpireUnpaidOrdersJob, SendUnpaidRemindersJob) run every 15 minutes.
# They must use index_orders_on_status_and_created_at, otherwise every run reads the whole
# orders table, which is what makes a big shop slow.
#
# With only a few rows PostgreSQL prefers reading the table anyway (it is cheaper), so the test
# turns that option off for its own transaction: if the index CAN serve the query, the plan uses it.
# If someone rewrites a scope in a way the index cannot serve, this test fails.
class OrderUnpaidIndexTest < ActiveSupport::TestCase
  INDEX = "index_orders_on_status_and_created_at".freeze

  def plan_for(relation)
    Order.connection.execute("SET LOCAL enable_seqscan = off") # only for this test's transaction
    relation.explain.inspect                                    # the EXPLAIN output as text
  end

  test "the orders table has the [status, created_at] index" do
    assert Order.connection.index_exists?(:orders, %i[status created_at], name: INDEX)
  end

  test "the expire sweep uses the index" do
    assert_includes plan_for(Order.expired_unpaid), INDEX
  end

  test "the reminder sweep uses the index" do
    assert_includes plan_for(Order.needs_payment_reminder), INDEX
  end
end
