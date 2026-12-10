# The cron jobs ExpireUnpaidOrdersJob and SendUnpaidRemindersJob run every 15 minutes and ask:
#   "pending orders created before/between <time>"  ->  WHERE status = 0 AND created_at < ...
# Without an index PostgreSQL reads the WHOLE orders table to answer, which gets slow as orders pile up.
# With [status, created_at] it jumps straight to the pending orders, already sorted by time,
# so the cost depends on how many orders are unpaid, not on how many orders exist.
#
# status comes first because the queries filter it with "=", and created_at second because they
# filter it with a range ("<", "between"). That order lets one index serve both queries.
class AddStatusAndCreatedAtIndexToOrders < ActiveRecord::Migration[8.1]
  # CONCURRENTLY builds the index without locking the table, so a big production table keeps
  # taking new orders while the index is built. It cannot run inside a transaction, hence this line.
  disable_ddl_transaction!

  def change
    add_index :orders, [ :status, :created_at ], algorithm: :concurrently
  end
end
