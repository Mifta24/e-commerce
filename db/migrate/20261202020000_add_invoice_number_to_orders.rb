class AddInvoiceNumberToOrders < ActiveRecord::Migration[8.1]
  def up
    add_column :orders, :invoice_number, :string
    add_index :orders, :invoice_number, unique: true

    # Fill in all existing orders, whatever their status. The date comes from the order creation time, in the Jakarta zone.
    execute <<~SQL
      UPDATE orders
      SET invoice_number = 'INV/' ||
        to_char(orders.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Asia/Jakarta', 'YYYYMMDD')
        || '/' || lpad(orders.id::text, 6, '0')
    SQL
  end

  def down
    remove_index :orders, :invoice_number
    remove_column :orders, :invoice_number
  end
end
