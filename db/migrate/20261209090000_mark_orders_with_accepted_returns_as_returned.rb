# Orders whose return was accepted before the "returned" status existed are still "completed".
# Raw SQL with the enum integers, so the migration does not depend on the models as they change later.
# order status: completed = 3, returned = 5; return request status: accepted = 3
class MarkOrdersWithAcceptedReturnsAsReturned < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      UPDATE orders SET status = 5, updated_at = NOW()
      WHERE status = 3
        AND id IN (SELECT order_id FROM return_requests WHERE status = 3)
    SQL
  end

  def down
    execute <<~SQL
      UPDATE orders SET status = 3, updated_at = NOW()
      WHERE status = 5
    SQL
  end
end
