class AddCompletedAtToOrders < ActiveRecord::Migration[8.1]
  def up
    add_column :orders, :completed_at, :datetime
    execute "UPDATE orders SET completed_at = updated_at WHERE status = 3"
  end

  def down
    remove_column :orders, :completed_at
  end
end
